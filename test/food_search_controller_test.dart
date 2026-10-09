import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/calories/data/food_catalog_repository.dart';
import 'package:savvy/features/calories/models/food_search_models.dart';
import 'package:savvy/features/calories/state/food_search_controller.dart';

import 'support/fake_session_controller.dart';

const _banana = FoodSearchResult(
  provider: 'usda',
  externalId: '1105073',
  name: 'Banana, raw',
  nutritionBasis: 'per_100g',
  kcal: 89.0,
  proteinG: 1.09,
  carbsG: 22.84,
  fatG: 0.33,
  dataComplete: true,
);

const _bananaBread = FoodSearchResult(
  provider: 'usda',
  externalId: '999',
  name: 'Banana bread',
  nutritionBasis: 'per_100g',
  kcal: 300.0,
  proteinG: 4,
  carbsG: 50,
  fatG: 10,
  dataComplete: true,
);

class FakeFoodCatalogRepository implements FoodCatalogRepository {
  int searchCallCount = 0;
  final Map<String, List<FoodSearchResult>> resultsByQuery = {};
  Object? failWith;
  Duration delay = Duration.zero;

  @override
  Future<List<FoodSearchResult>> search(
    String workspaceId,
    String query, {
    CancelToken? cancelToken,
  }) async {
    searchCallCount++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (cancelToken?.isCancelled ?? false) {
      throw const ApiException(message: 'cancelled', isCancelled: true);
    }
    final err = failWith;
    if (err != null) throw err;
    return resultsByQuery[query] ?? const [];
  }

  @override
  Future<FoodDetail> getDetail(String workspaceId, String provider, String externalId) {
    throw UnimplementedError();
  }
}

Future<ProviderContainer> makeContainer(FakeFoodCatalogRepository repo) async {
  final container = ProviderContainer(overrides: [
    foodCatalogRepositoryProvider.overrideWithValue(repo),
    fakeSessionOverride,
  ]);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  // FoodSearchController is `autoDispose` — across the real-time gaps these
  // tests await (the debounce Timer, the fake network delay), Riverpod
  // would otherwise tear the controller down and silently recreate a fresh
  // one on the next read, losing the pending Timer/CancelToken entirely.
  // A live subscription is the standard way to keep an autoDispose
  // provider alive for the duration of a test.
  container.listen(foodSearchControllerProvider, (_, _) {});
  return container;
}

/// Polls (bounded) until the controller reaches [status]. The debounce +
/// fake fetch are real timers, so a fixed sleep flakes when the machine is
/// busy; waiting for the state itself is deterministic and does not change
/// what is asserted.
Future<void> waitForStatus(ProviderContainer c, FoodSearchStatus status) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (c.read(foodSearchControllerProvider).status != status &&
      DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  group('FoodSearchController', () {
    test('a query below the minimum length never reaches the repository', () async {
      final repo = FakeFoodCatalogRepository();
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('b');
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(repo.searchCallCount, 0);
      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.idle);
    });

    test('debounces — rapid keystrokes within the debounce window fire only '
        'one search', () async {
      final repo = FakeFoodCatalogRepository()
        ..resultsByQuery['banane'] = [_banana];
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('ba');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      controller.onQueryChanged('ban');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      controller.onQueryChanged('banane');

      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(repo.searchCallCount, 1,
          reason: 'only the final, settled query should ever hit the network');
    });

    test('loading, then data, states are reported in order', () async {
      final repo = FakeFoodCatalogRepository()
        ..delay = const Duration(milliseconds: 100)
        ..resultsByQuery['banane'] = [_banana];
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('banane');
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.loading);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      final state = container.read(foodSearchControllerProvider);
      expect(state.status, FoodSearchStatus.data);
      expect(state.results, [_banana]);
    });

    test('an empty result list is reported as noMatch, not an error', () async {
      final repo = FakeFoodCatalogRepository(); // no entries registered
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('zzzznonexistent');
      await waitForStatus(container, FoodSearchStatus.noMatch);

      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.noMatch);
    });

    test('a 503 from the backend is reported as unavailable, distinct from '
        'a generic error', () async {
      final repo = FakeFoodCatalogRepository()
        ..failWith = const ApiException(message: 'down', statusCode: 503);
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('banane');
      await waitForStatus(container, FoodSearchStatus.unavailable);

      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.unavailable);
    });

    test('latest-query-wins: a slower earlier response never overwrites a '
        'newer one', () async {
      final repo = FakeFoodCatalogRepository()
        ..resultsByQuery['ban'] = [_bananaBread] // will resolve LATER (slow)
        ..resultsByQuery['banane'] = [_banana]; // will resolve FIRST (fast)
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      // Fire the slow "ban" query, then immediately supersede it with the
      // fast "banane" query — mirrors typing quickly past an intermediate
      // value. Each call replaces the repository's delay before it types,
      // simulating "ban" being slower to resolve than "banane".
      repo.delay = const Duration(milliseconds: 500);
      controller.onQueryChanged('ban');
      await Future<void>.delayed(const Duration(milliseconds: 450)); // let debounce fire
      repo.delay = const Duration(milliseconds: 50);
      controller.onQueryChanged('banane');

      await Future<void>.delayed(const Duration(milliseconds: 1200));

      final state = container.read(foodSearchControllerProvider);
      expect(state.results, [_banana],
          reason: 'the superseded "ban" response must never apply after "banane" won');
    });

    test('clearing the query resets to idle', () async {
      final repo = FakeFoodCatalogRepository()..resultsByQuery['banane'] = [_banana];
      final container = await makeContainer(repo);
      final controller = container.read(foodSearchControllerProvider.notifier);

      controller.onQueryChanged('banane');
      await waitForStatus(container, FoodSearchStatus.data);
      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.data);

      controller.onQueryChanged('');
      expect(container.read(foodSearchControllerProvider).status, FoodSearchStatus.idle);
      expect(container.read(foodSearchControllerProvider).results, isEmpty);
    });
  });
}

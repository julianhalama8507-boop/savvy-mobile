import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';

import 'support/northstar_fixtures.dart';

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeNorthstarRepository repo;
  late ProviderContainer container;

  NorthstarShoppingController notifier() =>
      container.read(northstarShoppingControllerProvider.notifier);
  NorthstarShoppingState state() =>
      container.read(northstarShoppingControllerProvider);

  Future<void> boot() async {
    container = ProviderContainer(
      overrides: [
        northstarShoppingRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
    );
    addTearDown(container.dispose);
    container.listen(northstarShoppingControllerProvider, (_, _) {});
    await _settle();
    await _settle();
  }

  setUp(() {
    repo =
        FakeNorthstarRepository()
          ..onFetch =
              (scope) async => projectionJson(
                scope: scope.wire,
                items: [
                  projectionItemJson(
                    key: 'reis:g',
                    pricePerUnit: 0.01,
                    totalPrice: 5,
                  ),
                  projectionItemJson(
                    key: 'milch:ml',
                    name: 'Milch',
                    unit: 'ml',
                  ),
                ],
              );
  });

  test('loads the personal projection by default', () async {
    await boot();
    expect(repo.fetchedScopes, [NorthstarShoppingScope.personal]);
    expect(state().scope, NorthstarShoppingScope.personal);
    expect(state().projection.requireValue.items, hasLength(2));
  });

  test(
    'a failed BACKGROUND refresh keeps the list the user is looking at',
    () async {
      await boot();
      expect(state().projection.requireValue.items, hasLength(2));

      repo.onFetch = (_) async => throw StateError('offline');
      await notifier().refresh();

      expect(state().projection.hasValue, isTrue);
      expect(state().projection.hasError, isFalse);
      expect(state().projection.requireValue.items, hasLength(2));
    },
  );

  test('a first LOAD that fails is an error with nothing to show', () async {
    repo.onFetch = (_) async => throw StateError('offline');
    await boot();

    expect(state().projection.hasError, isTrue);
    expect(state().projection.hasValue, isFalse);
  });

  test(
    'switching scope clears selection and reloads with the new scope',
    () async {
      await boot();
      notifier().toggleSelected('reis:g');
      expect(state().selectedKeys, {'reis:g'});

      await notifier().setScope(NorthstarShoppingScope.household);
      expect(repo.fetchedScopes.last, NorthstarShoppingScope.household);
      expect(state().selectedKeys, isEmpty);
      expect(
        state().projection.requireValue.scope,
        NorthstarShoppingScope.household,
      );
    },
  );

  test(
    'a stale response from a previous scope never overwrites a newer one',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      repo.onFetch = (scope) {
        if (scope == NorthstarShoppingScope.personal) return slow.future;
        return Future.value(
          projectionJson(
            scope: 'household',
            items: [projectionItemJson(key: 'hh:g', name: 'Haushaltsreis')],
          ),
        );
      };
      await boot();
      await notifier().setScope(NorthstarShoppingScope.household);
      slow.complete(projectionJson(items: [projectionItemJson(key: 'old:g')]));
      await _settle();
      await _settle();
      final items = state().projection.requireValue.items;
      expect(items.single.projectionKey, 'hh:g');
    },
  );

  test('a load failure is surfaced, not swallowed', () async {
    repo.onFetch = (_) async => throw serverError();
    await boot();
    expect(state().projection.hasError, isTrue);
  });

  test(
    'finish sends the exact payload with a null price and a stable key',
    () async {
      await boot();
      notifier().toggleSelected('reis:g');
      expect(await notifier().finish(), isTrue);

      final req = repo.finishRequests.single;
      expect(req.scope, NorthstarShoppingScope.personal);
      expect(req.finishKey, isNotEmpty);
      final line = req.toJson()['lines'] as List;
      expect((line.single as Map)['price_per_unit'], isNull);
      expect((line.single as Map)['amount'], 500);
      expect(state().selectedKeys, isEmpty);
      expect(notifier().debugFinishKey, isNull, reason: 'cleared on success');
      // The projection was re-read after the purchase.
      expect(repo.fetchedScopes.length, greaterThanOrEqualTo(2));
    },
  );

  test(
    'a failed finish keeps the key; retrying the same basket reuses it',
    () async {
      await boot();
      var calls = 0;
      repo.onFinish = (_) async {
        calls++;
        if (calls == 1) throw serverError('kaputt');
        return {
          'inventory_item_ids': [1],
          'fulfilments': <dynamic>[],
          'replayed': false,
        };
      };
      notifier().toggleSelected('reis:g');
      expect(await notifier().finish(), isFalse);
      expect(state().finishError, 'kaputt');
      expect(state().finishing, isFalse);
      expect(state().selectedKeys, {'reis:g'}, reason: 'basket kept for retry');
      final firstKey = repo.finishRequests.first.finishKey;
      expect(notifier().debugFinishKey, firstKey);

      expect(await notifier().finish(), isTrue);
      expect(repo.finishRequests[1].finishKey, firstKey);
    },
  );

  test(
    'changing the basket after a failure creates a new checkout key',
    () async {
      await boot();
      repo.onFinish = (_) async => throw serverError();
      notifier().toggleSelected('reis:g');
      await notifier().finish();
      final firstKey = repo.finishRequests.first.finishKey;

      notifier().toggleSelected('milch:ml');
      expect(notifier().debugFinishKey, isNull);
      await notifier().finish();
      expect(repo.finishRequests.last.finishKey, isNot(firstKey));
    },
  );

  test('a second finish while one is in flight is ignored', () async {
    await boot();
    final gate = Completer<Map<String, dynamic>>();
    repo.onFinish = (_) => gate.future;
    notifier().toggleSelected('reis:g');
    final first = notifier().finish();
    await _settle();
    expect(state().finishing, isTrue);
    expect(await notifier().finish(), isFalse);
    gate.complete({
      'inventory_item_ids': [1],
      'fulfilments': <dynamic>[],
      'replayed': false,
    });
    expect(await first, isTrue);
    expect(repo.finishRequests, hasLength(1));
  });

  test('finish with nothing selected does nothing', () async {
    await boot();
    expect(await notifier().finish(), isFalse);
    expect(repo.finishRequests, isEmpty);
  });

  test(
    'selection is pruned when the projection no longer contains a row',
    () async {
      await boot();
      notifier().toggleSelected('reis:g');
      repo.onFetch =
          (scope) async => projectionJson(
            items: [
              projectionItemJson(key: 'milch:ml', name: 'Milch', unit: 'ml'),
            ],
          );
      await notifier().refresh();
      expect(state().selectedKeys, isEmpty);
    },
  );
}

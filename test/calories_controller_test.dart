import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/calories/data/calories_repository.dart';
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/calories/models/food_search_models.dart';
import 'package:savvy/features/calories/state/calories_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-011B Phase 1 / SPEC-015C — no network: fake repositories are
/// injected via provider overrides, mirroring the pattern in
/// `test/ai_controller_test.dart`.
///
/// Rewritten for SPEC-015C against the CURRENT real contract
/// (`calories_repository.dart` / `calories_models.dart`) — the previous
/// revision of this file predated the SPEC-011F rewrite and used a
/// nonexistent `RecentLoggableProduct` class, an int `id`, and an int
/// `deleteLog` signature that never matched the live `CaloriesRepository`
/// interface. See `calories_models_test.dart`'s header for the same note.

Map<String, dynamic> _todayJson({double total = 0}) => {
      'workspace_id': 'default-workspace',
      'date': '2026-08-07',
      'day_state': 'LUNCH_PENDING',
      'recommendation': {
        'plan_id': null,
        'slot': null,
        'recipe': null,
        'reason': null,
      },
      'tiles': [
        {'key': 'budget', 'label': 'Budget', 'value': '1', 'hint': ''},
        {'key': 'calories', 'label': 'Kalorien', 'value': '1', 'hint': ''},
        {'key': 'expiry', 'label': 'Ablauf', 'value': '1', 'hint': ''},
        {'key': 'shopping', 'label': 'Einkauf', 'value': '1', 'hint': ''},
      ],
      'macros': {
        'total': total,
        'goal': 2200,
        'remaining': 2200 - total,
        'pct': total / 2200,
        'over': total > 2200,
        'carbs': 0.0,
        'protein': 0.0,
        'fat': 0.0,
        'carbs_goal': 247,
        'protein_goal': 137,
        'fat_goal': 73,
      },
      'plan': <dynamic>[],
    };

class FakeTodayRepository implements TodayRepository {
  int fetchCount = 0;
  double totalOnNextFetch = 0;

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async {
    fetchCount++;
    return TodayResponse.fromJson(_todayJson(total: totalOnNextFetch));
  }

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();

  // SPEC-025B: unused by this test file.
  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) =>
      throw UnimplementedError();

  // SPEC-025A: unused by this test file.
  @override
  Future<TodayActionEventResult> recordShown(
          String workspaceId, NextBestAction action,
          {required String idempotencyKey}) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> dismiss(
          String workspaceId, String exposureId, DismissReason reason) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> snooze(
          String workspaceId, String exposureId, SnoozeWindow window) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> sendFeedback(
          String workspaceId, String exposureId, {required bool positive}) =>
      throw UnimplementedError();

  @override
  Future<TodayActionAcceptResult> accept(
          String workspaceId, String exposureId, NextBestAction action) =>
      throw UnimplementedError();
}

class FakeCaloriesRepository implements CaloriesRepository {
  int logCallCount = 0;
  int logFromFoodCallCount = 0;
  int deleteCallCount = 0;
  int listCallCount = 0;
  int extractDraftCallCount = 0;
  final List<Map<String, String>> extractDraftCalls = [];
  final List<CalorieLogEntry> logs = [];
  Object? failLogWith;
  Object? failDeleteWith;
  Object? failExtractWith;
  Object? failExtractOnceWith;
  /// Consumed first, in order: an Exception is thrown, a draft is returned.
  final List<Object> extractScript = [];
  final List<FoodLogRequest> logRequests = [];
  NutritionLogDraftResult? nextDraft;
  int _nextId = 1;

  @override
  Future<List<CalorieLogEntry>> fetchTodayLogs(String workspaceId) async {
    listCallCount++;
    return List.unmodifiable(logs);
  }

  @override
  Future<CalorieLogEntry> logFood(String workspaceId, FoodLogRequest request) async {
    logCallCount++;
    logRequests.add(request);
    final err = failLogWith;
    if (err != null) throw err;
    final entry = CalorieLogEntry(
      id: '${_nextId++}',
      itemName: request.name,
      calories: request.kcal,
      date: DateTime(2026, 8, 7),
      source: request.source,
      carbsG: request.carbsG,
      proteinG: request.proteinG,
      fatG: request.fatG,
    );
    logs.insert(0, entry);
    return entry;
  }

  @override
  Future<CalorieLogEntry> logFromFood(String workspaceId, LogFromFoodRequest request) async {
    logFromFoodCallCount++;
    final err = failLogWith;
    if (err != null) throw err;
    final entry = CalorieLogEntry(
      id: '${_nextId++}',
      itemName: 'Catalog Food',
      calories: 106.8,
      date: DateTime(2026, 8, 7),
      source: request.provider == 'usda' ? 'food_search' : 'barcode_scan',
      provider: request.provider,
      providerExternalId: request.externalId,
      quantityValue: request.quantityValue,
      quantityUnit: request.quantityUnit,
    );
    logs.insert(0, entry);
    return entry;
  }

  @override
  Future<void> deleteLog(String workspaceId, String logId) async {
    deleteCallCount++;
    final err = failDeleteWith;
    if (err != null) throw err;
    logs.removeWhere((e) => e.id == logId);
  }

  @override
  Future<NutritionLogDraftResult> extractNutritionLogDraft(
      String workspaceId, String transcript) async {
    extractDraftCallCount++;
    extractDraftCalls.add({'workspaceId': workspaceId, 'transcript': transcript});
    if (extractScript.isNotEmpty) {
      final next = extractScript.removeAt(0);
      if (next is NutritionLogDraftResult) return next;
      throw next;
    }
    final once = failExtractOnceWith;
    if (once != null) {
      failExtractOnceWith = null;
      throw once;
    }
    final err = failExtractWith;
    if (err != null) throw err;
    return nextDraft ??
        const NutritionLogDraftResult(
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-draft',
        );
  }
}

Future<ProviderContainer> makeContainer(
  FakeCaloriesRepository caloriesRepo,
  FakeTodayRepository todayRepo,
) async {
  final container = ProviderContainer(overrides: [
    caloriesRepositoryProvider.overrideWithValue(caloriesRepo),
    todayRepositoryProvider.overrideWithValue(todayRepo),
    fakeSessionOverride,
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
  ]);
  addTearDown(container.dispose);
  // AsyncNotifier.build() always completes via a microtask, even with no
  // `await` inside it — so without this, the very first synchronous read
  // of a controller that depends on activeWorkspaceIdProvider can race
  // FakeSessionController still being AsyncLoading and throw. In
  // production this race cannot happen because AppGate only mounts
  // workspace-scoped screens once sessionControllerProvider is already
  // AsyncData; tests have to wait for that explicitly instead.
  await container.read(sessionControllerProvider.future);
  return container;
}

void main() {
  group('CaloriesLogController — canonical state boundary', () {
    test('build() fetches the log list once and owns no daily total', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);

      final logs = await container.read(caloriesLogControllerProvider.future);

      expect(logs, isEmpty);
      expect(caloriesRepo.listCallCount, 1);
      expect(todayRepo.fetchCount, 0,
          reason: 'reading the log list alone must not touch /today');
    });

    test('empty log state parses to an empty, non-null list', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);

      final logs = await container.read(caloriesLogControllerProvider.future);
      expect(logs, isA<List<CalorieLogEntry>>());
      expect(logs, isEmpty);
    });

    test('createLog persists via the repository and refreshes both the '
        'log list and the canonical Today aggregate', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository()..totalOnNextFetch = 0;
      final container = await makeContainer(caloriesRepo, todayRepo);

      await container.read(caloriesLogControllerProvider.future);
      await container.read(todayControllerProvider.future);
      todayRepo.totalOnNextFetch = 105; // what /today would report next

      await container
          .read(caloriesLogControllerProvider.notifier)
          .createLog(const FoodLogRequest(name: 'Banane', kcal: 105));

      expect(caloriesRepo.logCallCount, 1);
      final logs = container.read(caloriesLogControllerProvider).value!;
      expect(logs, hasLength(1));
      expect(logs.first.itemName, 'Banane');

      // Today invalidation after create: the canonical aggregate reflects
      // the fake backend's next answer, proving a refresh actually ran.
      final today = container.read(todayControllerProvider).value!;
      expect(today.macros.total, 105);
      expect(todayRepo.fetchCount, 2, // initial build + post-create refresh
          reason: 'creating a log must refresh /today, not just the list');
    });

    test('logFromFood (SPEC-015C) persists via the repository and refreshes '
        'both the log list and Today, exactly like createLog', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository()..totalOnNextFetch = 0;
      final container = await makeContainer(caloriesRepo, todayRepo);

      await container.read(caloriesLogControllerProvider.future);
      await container.read(todayControllerProvider.future);
      todayRepo.totalOnNextFetch = 106.8;

      await container.read(caloriesLogControllerProvider.notifier).logFromFood(
            const LogFromFoodRequest(
              provider: 'usda',
              externalId: '1105073',
              quantityValue: 120,
            ),
          );

      expect(caloriesRepo.logFromFoodCallCount, 1);
      final logs = container.read(caloriesLogControllerProvider).value!;
      expect(logs, hasLength(1));
      expect(logs.first.provider, 'usda');
      expect(logs.first.providerExternalId, '1105073');

      final today = container.read(todayControllerProvider).value!;
      expect(today.macros.total, 106.8);
      expect(todayRepo.fetchCount, 2,
          reason: 'logFromFood must refresh /today, not just the list');
    });

    test('deleteLog removes via the repository and refreshes both providers',
        () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);

      await container
          .read(caloriesLogControllerProvider.notifier)
          .createLog(const FoodLogRequest(name: 'Apfel', kcal: 80));
      final createdId =
          container.read(caloriesLogControllerProvider).value!.first.id;
      final fetchesAfterCreate = todayRepo.fetchCount;

      todayRepo.totalOnNextFetch = 0;
      await container
          .read(caloriesLogControllerProvider.notifier)
          .deleteLog(createdId);

      expect(caloriesRepo.deleteCallCount, 1);
      expect(container.read(caloriesLogControllerProvider).value, isEmpty);
      expect(todayRepo.fetchCount, fetchesAfterCreate + 1,
          reason: 'deleting a log must also refresh /today');
    });

    test('failed log submission surfaces the error and changes nothing',
        () async {
      final caloriesRepo = FakeCaloriesRepository()
        ..failLogWith = DioException(
          requestOptions: RequestOptions(path: '/nutrition/ws/log'),
        );
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);

      await container.read(caloriesLogControllerProvider.future);

      await expectLater(
        container
            .read(caloriesLogControllerProvider.notifier)
            .createLog(const FoodLogRequest(name: 'Fehler', kcal: 1)),
        throwsA(anything),
      );
      expect(container.read(caloriesLogControllerProvider).value, isEmpty);
    });

    test('a debounced estimate (429 ai_debounced) is retried once, never lost',
        () async {
      final caloriesRepo = FakeCaloriesRepository()
        ..failExtractOnceWith = const ApiException(
          message: 'Zu schnell hintereinander',
          statusCode: 429,
          detail: {'code': 'ai_debounced', 'retry_after': 0.2},
        )
        ..nextDraft = const NutritionLogDraftResult(
          description: '1 Banane',
          kcal: 90,
          proteinG: 1,
          carbsG: 20,
          fatG: 0.3,
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-2',
        );
      final container =
          await makeContainer(caloriesRepo, FakeTodayRepository());
      final draft = await container
          .read(caloriesLogControllerProvider.notifier)
          .runNutritionLogDraft('1 Banane');
      expect(draft.hasDraft, isTrue);
      expect(caloriesRepo.extractDraftCallCount, 2);
      expect(caloriesRepo.logCallCount, 0, reason: 'estimating never saves');
    });

    test('runNutritionLogDraft (POL-57) is read-only — no list/Today refresh '
        'follows', () async {
      final caloriesRepo = FakeCaloriesRepository()
        ..nextDraft = const NutritionLogDraftResult(
          description: '250g Skyr',
          kcal: 130,
          proteinG: 20,
          carbsG: 8,
          fatG: 0.5,
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-1',
        );
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);
      await container.read(caloriesLogControllerProvider.future);
      await container.read(todayControllerProvider.future);
      final fetchesBefore = todayRepo.fetchCount;

      final draft = await container
          .read(caloriesLogControllerProvider.notifier)
          .runNutritionLogDraft('250g Skyr');

      expect(draft.hasDraft, isTrue);
      expect(draft.description, '250g Skyr');
      expect(caloriesRepo.extractDraftCallCount, 1);
      expect(caloriesRepo.extractDraftCalls.single['transcript'], '250g Skyr');
      expect(container.read(caloriesLogControllerProvider).value, isEmpty,
          reason: 'extraction alone must never persist a log entry');
      expect(todayRepo.fetchCount, fetchesBefore,
          reason: 'extraction is read-only — Today must not be refreshed');
    });

    test('an unavailable draft result carries no fabricated numbers',
        () async {
      final caloriesRepo = FakeCaloriesRepository()
        ..nextDraft = const NutritionLogDraftResult(
          status: 'unavailable',
          provider: 'unavailable',
          degraded: true,
          errorCode: 'ai_disabled',
          requestId: 'req-2',
        );
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);

      final draft = await container
          .read(caloriesLogControllerProvider.notifier)
          .runNutritionLogDraft('Nudeln mit Pesto');

      expect(draft.isUnavailable, isTrue);
      expect(draft.hasDraft, isFalse);
      expect(draft.kcal, isNull);
      expect(draft.description, isNull);
    });
  });

  group('CaloriesUiController — double-submit / double-delete guards', () {
    test('a second manual submit while one is in flight is ignored', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);
      final ui = container.read(caloriesUiControllerProvider.notifier);

      final first =
          ui.submitManualLog(const FoodLogRequest(name: 'A', kcal: 10));
      final second =
          ui.submitManualLog(const FoodLogRequest(name: 'B', kcal: 20));

      await Future.wait([first, second]);
      expect(caloriesRepo.logCallCount, 1,
          reason: 'the concurrent second submit must be dropped, not queued');
    });

    test('submitFromFood shares the same in-flight guard as submitManualLog',
        () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);
      final ui = container.read(caloriesUiControllerProvider.notifier);

      final first = ui.submitManualLog(const FoodLogRequest(name: 'A', kcal: 10));
      final second = ui.submitFromFood(
        const LogFromFoodRequest(provider: 'usda', externalId: '1', quantityValue: 100),
      );

      await Future.wait([first, second]);
      expect(caloriesRepo.logCallCount + caloriesRepo.logFromFoodCallCount, 1,
          reason: 'manual and catalog submit share one in-flight guard');
    });

    test('a second delete for the same row while one is in flight is ignored',
        () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);
      await container
          .read(caloriesLogControllerProvider.notifier)
          .createLog(const FoodLogRequest(name: 'A', kcal: 10));
      final id = container.read(caloriesLogControllerProvider).value!.first.id;
      final ui = container.read(caloriesUiControllerProvider.notifier);

      final first = ui.deleteLog(id);
      final second = ui.deleteLog(id);

      await Future.wait([first, second]);
      expect(caloriesRepo.deleteCallCount, 1);
    });

    test('a backend delete failure is surfaced, not swallowed', () async {
      final caloriesRepo = FakeCaloriesRepository();
      final todayRepo = FakeTodayRepository();
      final container = await makeContainer(caloriesRepo, todayRepo);
      await container
          .read(caloriesLogControllerProvider.notifier)
          .createLog(const FoodLogRequest(name: 'A', kcal: 10));
      final id = container.read(caloriesLogControllerProvider).value!.first.id;

      caloriesRepo.failDeleteWith = DioException(
        requestOptions: RequestOptions(path: '/nutrition/ws/log/$id'),
      );
      final ui = container.read(caloriesUiControllerProvider.notifier);

      final ok = await ui.deleteLog(id);

      expect(ok, isFalse);
      expect(container.read(caloriesUiControllerProvider).submitError,
          isNotNull);
    });
  });
}

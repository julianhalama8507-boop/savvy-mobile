import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/meals/data/meals_repository.dart';
import 'package:savvy/features/meals/models/meal_plan_models.dart';
import 'package:savvy/features/meals/state/weekly_plan_controller.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';

/// POL-57 P0E — focused tests for `WeeklyPlanController`: the
/// generate-and-propagate sequence (create real meals, then refresh Today
/// and apply the plan to Shopping — see the controller's own docstring for
/// why both follow-ups matter), double-submit guarding, and honest error
/// surfacing.
class FakeMealsRepository implements MealsRepository {
  int generateCallCount = 0;
  final List<Map<String, dynamic>> generateCalls = [];
  WeeklyPlanResult? nextResult;
  Object? failWith;

  @override
  Future<List<MealPlanItem>> fetchMealPlan(
    String workspaceId, {
    required DateTime startDate,
    required DateTime endDate,
  }) async =>
      const [];

  @override
  Future<WeeklyPlanResult> generateWeeklyPlan(
    String workspaceId, {
    required WeeklyPlanMode mode,
    required WeeklyPlanDietary dietary,
    DateTime? startDate,
  }) async {
    generateCallCount++;
    generateCalls.add({
      'workspaceId': workspaceId,
      'mode': mode.apiValue,
      'dietary': dietary.apiValue,
    });
    final err = failWith;
    if (err != null) throw err;
    return nextResult ??
        const WeeklyPlanResult(created: [], conflicts: [], recipeIdsUsed: []);
  }
}

MealPlanItem _meal({String slot = 'dinner', String name = 'Nudeln'}) =>
    MealPlanItem(
      id: 'meal-1',
      date: DateTime(2026, 9, 29),
      slot: slot,
      name: name,
      recipeId: 'recipe-1',
      servings: 1,
      status: 'pending',
      plannedKcal: 480,
    );

Future<ProviderContainer> makeContainer({
  required FakeMealsRepository mealsRepo,
  required FakeShoppingRepository shoppingRepo,
  required FakeTodayRepository todayRepo,
}) async {
  final container = ProviderContainer(overrides: [
    mealsRepositoryProvider.overrideWithValue(mealsRepo),
    shoppingRepositoryProvider.overrideWithValue(shoppingRepo),
    todayRepositoryProvider.overrideWithValue(todayRepo),
    activeWorkspaceIdProvider.overrideWithValue('ws-weekly-plan-test'),
    activeUserIdProvider.overrideWithValue(1),
    householdSnapshotProvider.overrideWithValue(
      Household.soloFallback('ws-weekly-plan-test', 1),
    ),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
  ]);
  addTearDown(container.dispose);
  // Keeps the autoDispose WeeklyPlanController alive across the test's
  // multiple `container.read`s — without an active listener, Riverpod may
  // tear the notifier down (and silently rebuild a fresh default instance
  // on the next read) once nothing is watching it between statements.
  container.listen(weeklyPlanControllerProvider, (_, _) {});
  await container.read(todayControllerProvider.future);
  return container;
}

void main() {
  test('a successful generation refreshes Today and applies the plan to '
      'Shopping', () async {
    final mealsRepo = FakeMealsRepository()
      ..nextResult = WeeklyPlanResult(
        created: [_meal()], conflicts: const [], recipeIdsUsed: const ['recipe-1'],
      );
    final shoppingRepo = FakeShoppingRepository();
    final todayRepo = FakeTodayRepository();
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: shoppingRepo, todayRepo: todayRepo,
    );
    final fetchesBefore = todayRepo.fetchCount;

    await container.read(weeklyPlanControllerProvider.notifier).generate(
          mode: WeeklyPlanMode.fresh,
          dietary: WeeklyPlanDietary.none,
        );

    final state = container.read(weeklyPlanControllerProvider);
    expect(state.isGenerating, isFalse);
    expect(state.error, isNull);
    expect(state.result?.created, hasLength(1));
    expect(mealsRepo.generateCalls.single['mode'], 'fresh');
    expect(mealsRepo.generateCalls.single['dietary'], 'none');
    expect(todayRepo.fetchCount, greaterThan(fetchesBefore));
    expect(shoppingRepo.applyPlanCalls, isNotEmpty);
  });

  test('an empty result (every target was a conflict) still refreshes '
      'Today but never calls Shopping\'s apply-plan for nothing', () async {
    final mealsRepo = FakeMealsRepository()
      ..nextResult = WeeklyPlanResult(
        created: const [],
        conflicts: [WeeklyPlanConflict(date: DateTime(2026, 9, 29), slot: 'dinner')],
        recipeIdsUsed: const [],
      );
    final shoppingRepo = FakeShoppingRepository();
    final todayRepo = FakeTodayRepository();
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: shoppingRepo, todayRepo: todayRepo,
    );
    final fetchesBefore = todayRepo.fetchCount;

    await container.read(weeklyPlanControllerProvider.notifier).generate(
          mode: WeeklyPlanMode.mealPrep,
          dietary: WeeklyPlanDietary.vegan,
        );

    expect(todayRepo.fetchCount, greaterThan(fetchesBefore));
    expect(shoppingRepo.applyPlanCalls, isEmpty);
  });

  test('P0: a 409 "restrictions cannot be verified" refusal is shown verbatim, '
      'nothing is applied to Shopping and no success is claimed', () async {
    const reason = 'Automatische Rezeptvorschläge und Wochenplanung sind nicht '
        'möglich, solange Einschränkungen (z. B. Allergien) in deinem Profil '
        'stehen: POLAWARE kann nicht prüfen, ob ein Rezept dazu passt.';
    final mealsRepo = FakeMealsRepository()
      ..failWith = const ApiException(message: reason, statusCode: 409);
    final shoppingRepo = FakeShoppingRepository();
    final todayRepo = FakeTodayRepository();
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: shoppingRepo, todayRepo: todayRepo,
    );

    await container.read(weeklyPlanControllerProvider.notifier).generate(
          mode: WeeklyPlanMode.fresh,
          dietary: WeeklyPlanDietary.none,
        );

    final state = container.read(weeklyPlanControllerProvider);
    expect(state.error, reason);
    expect(state.result, isNull, reason: 'no plan result, so no success state');
    expect(shoppingRepo.applyPlanCalls, isEmpty);
  });

  test('a backend failure is surfaced as a safe message, not thrown',
      () async {
    final mealsRepo = FakeMealsRepository()
      ..failWith = const ApiException(
          message: 'Plan konnte nicht erstellt werden.', statusCode: 500);
    final shoppingRepo = FakeShoppingRepository();
    final todayRepo = FakeTodayRepository();
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: shoppingRepo, todayRepo: todayRepo,
    );

    await container.read(weeklyPlanControllerProvider.notifier).generate(
          mode: WeeklyPlanMode.fresh,
          dietary: WeeklyPlanDietary.none,
        );

    final state = container.read(weeklyPlanControllerProvider);
    expect(state.isGenerating, isFalse);
    expect(state.error, 'Plan konnte nicht erstellt werden.');
    expect(state.result, isNull);
    expect(shoppingRepo.applyPlanCalls, isEmpty);
  });

  test('a DioException without a safe message falls back to a generic '
      'German error, never a raw exception string', () async {
    final mealsRepo = FakeMealsRepository()
      ..failWith = DioException(requestOptions: RequestOptions(path: '/meals/ws/weekly-plan'));
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: FakeShoppingRepository(),
      todayRepo: FakeTodayRepository(),
    );

    await container.read(weeklyPlanControllerProvider.notifier).generate(
          mode: WeeklyPlanMode.fresh,
          dietary: WeeklyPlanDietary.none,
        );

    expect(container.read(weeklyPlanControllerProvider).error,
        'Plan konnte nicht erstellt werden.');
  });

  test('a second generate call while one is in flight is ignored', () async {
    final mealsRepo = FakeMealsRepository();
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: FakeShoppingRepository(),
      todayRepo: FakeTodayRepository(),
    );
    final notifier = container.read(weeklyPlanControllerProvider.notifier);

    final first = notifier.generate(mode: WeeklyPlanMode.fresh, dietary: WeeklyPlanDietary.none);
    final second = notifier.generate(mode: WeeklyPlanMode.mealPrep, dietary: WeeklyPlanDietary.vegan);

    await Future.wait([first, second]);
    expect(mealsRepo.generateCallCount, 1);
  });

  test('reset() clears result/error back to the initial question state',
      () async {
    final mealsRepo = FakeMealsRepository()
      ..nextResult = WeeklyPlanResult(
        created: [_meal()], conflicts: const [], recipeIdsUsed: const ['recipe-1'],
      );
    final container = await makeContainer(
      mealsRepo: mealsRepo, shoppingRepo: FakeShoppingRepository(),
      todayRepo: FakeTodayRepository(),
    );
    final notifier = container.read(weeklyPlanControllerProvider.notifier);
    await notifier.generate(mode: WeeklyPlanMode.fresh, dietary: WeeklyPlanDietary.none);
    expect(container.read(weeklyPlanControllerProvider).result, isNotNull);

    notifier.reset();

    final state = container.read(weeklyPlanControllerProvider);
    expect(state.result, isNull);
    expect(state.error, isNull);
    expect(state.isGenerating, isFalse);
  });
}

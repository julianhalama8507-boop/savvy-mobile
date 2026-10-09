import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';
import 'package:savvy/features/profile/state/nutrition_recalculation_controller.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-015A — the recalculation flow's race-safety and cross-domain
/// refresh, driven entirely through a fake [ProfileRepository] (no
/// network). Mirrors the fake-repository pattern in
/// `test/calories_controller_test.dart`.

NutritionBaselinePreview _preview({
  int dailyCalories = 2000,
  String bodyProfileUpdatedAt = '2026-01-01T00:00:00+00:00',
}) =>
    NutritionBaselinePreview(
      dailyCalories: dailyCalories,
      proteinG: 150,
      carbsG: 200,
      fatG: 67,
      bmr: 1500,
      tdee: 2300,
      clampedToMinimum: false,
      sexAssumptionNote: '',
      bodyProfileUpdatedAt: bodyProfileUpdatedAt,
    );

class FakeProfileRepository implements ProfileRepository {
  int calculateCallCount = 0;
  int confirmCallCount = 0;
  NutritionBaselinePreview Function()? nextPreview;
  Object? failConfirmWith;
  NutritionBaseline? lastConfirmed;

  @override
  Future<AuthUser> getCurrentUser() async =>
      const AuthUser(id: 1, email: 'test@example.com', displayName: 'Test User');

  @override
  Future<AuthUser> updateDisplayName(String displayName) => throw UnimplementedError();

  @override
  Future<BodyProfile?> getBodyProfile() async => BodyProfile(
        age: 30,
        heightCm: 175,
        weightKg: 75,
        activityLevel: ActivityLevel.moderate,
        calculationSex: CalculationSex.male,
        updatedAt: '2026-01-01T00:00:00+00:00',
      );

  @override
  Future<BodyProfile> putBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) =>
      throw UnimplementedError();

  @override
  Future<DietaryProfile?> getDietaryProfile() async => null;

  @override
  Future<DietaryProfile> putDietaryProfile({
    required DietaryPreference dietaryPreference,
    required List<String> restrictions,
  }) =>
      throw UnimplementedError();

  @override
  Future<NutritionBaseline?> getNutritionBaseline() async => lastConfirmed;

  @override
  Future<NutritionBaselinePreview> calculateNutritionBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) async {
    calculateCallCount++;
    return (nextPreview ?? _preview)();
  }

  @override
  Future<NutritionBaseline> confirmNutritionBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) async {
    confirmCallCount++;
    final err = failConfirmWith;
    if (err != null) throw err;
    lastConfirmed = NutritionBaseline(
      dailyCalories: preview.dailyCalories + calorieAdjustmentKcal,
      proteinG: preview.proteinG,
      carbsG: preview.carbsG,
      fatG: preview.fatG,
      source: 'calculated',
      goalType: goalType,
      weightChangeRateKgPerWeek: weightChangeRateKgPerWeek,
      calculatedAt: '2026-01-01T00:00:00+00:00',
      confirmedAt: '2026-01-01T00:00:00+00:00',
    );
    return lastConfirmed!;
  }

  @override
  Future<UserExperienceProfile?> getExperienceProfile() => throw UnimplementedError();

  @override
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) =>
      throw UnimplementedError();
}

class FakeTodayRepository implements TodayRepository {
  int fetchCount = 0;

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) =>
      throw UnimplementedError();

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async {
    fetchCount++;
    return TodayResponse.fromJson({
      'workspace_id': workspaceId,
      'date': '2026-08-07',
      'day_state': 'LUNCH_PENDING',
      'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0,
        'goal': 2000,
        'remaining': 2000.0,
        'pct': 0.0,
        'over': false,
        'carbs': 0.0,
        'protein': 0.0,
        'fat': 0.0,
        'carbs_goal': 200,
        'protein_goal': 150,
        'fat_goal': 67,
      },
      'plan': <dynamic>[],
    });
  }

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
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

Future<ProviderContainer> _makeContainer(FakeProfileRepository repo, FakeTodayRepository today) async {
  final container = ProviderContainer(overrides: [
    profileRepositoryProvider.overrideWithValue(repo),
    todayRepositoryProvider.overrideWithValue(today),
    fakeSessionOverride,
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
  ]);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  return container;
}

void main() {
  group('NutritionRecalculationController — calculate', () {
    test('canCalculate requires a goal, and a rate only for weightChange', () async {
      final repo = FakeProfileRepository();
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);

      expect(container.read(nutritionRecalculationControllerProvider).canCalculate, isFalse);

      notifier.selectGoal(GoalType.health);
      expect(container.read(nutritionRecalculationControllerProvider).canCalculate, isTrue);

      notifier.selectGoal(GoalType.weightChange);
      expect(container.read(nutritionRecalculationControllerProvider).canCalculate, isFalse);

      notifier.setWeightChangeRate(-0.3);
      expect(container.read(nutritionRecalculationControllerProvider).canCalculate, isTrue);
    });

    test('calculate() populates the preview exactly as the backend returned it', () async {
      final repo = FakeProfileRepository();
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);

      await notifier.calculate();

      final state = container.read(nutritionRecalculationControllerProvider);
      expect(state.preview, isNotNull);
      expect(state.preview!.dailyCalories, 2000);
      expect(repo.calculateCallCount, 1);
    });

    test('initializeFromExisting preselects the confirmed goal', () async {
      final repo = FakeProfileRepository();
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);

      notifier.initializeFromExisting(const NutritionBaseline(
        dailyCalories: 2200,
        proteinG: 165,
        carbsG: 220,
        fatG: 73,
        source: 'calculated',
        goalType: GoalType.muscleGain,
        weightChangeRateKgPerWeek: null,
        calculatedAt: '2026-01-01T00:00:00+00:00',
        confirmedAt: '2026-01-01T00:00:00+00:00',
      ));

      expect(container.read(nutritionRecalculationControllerProvider).goalType, GoalType.muscleGain);
    });
  });

  group('NutritionRecalculationController — confirm success cross-domain refresh', () {
    test('confirm() refreshes ProfileController and invalidates Today/Calories', () async {
      final repo = FakeProfileRepository();
      final today = FakeTodayRepository();
      final container = await _makeContainer(repo, today);

      // Warm both providers so we can observe them being invalidated/refetched.
      await container.read(profileControllerProvider.future);
      await container.read(todayControllerProvider.future);
      final todayFetchesBeforeConfirm = today.fetchCount;

      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);
      await notifier.calculate();

      final confirmed = await notifier.confirm();

      expect(confirmed, isTrue);
      expect(repo.confirmCallCount, 1);
      expect(container.read(nutritionRecalculationControllerProvider).preview, isNull);

      // ProfileController must have refreshed and now reads the new baseline.
      final profileState = container.read(profileControllerProvider).value!;
      expect(profileState.nutritionBaseline?.dailyCalories, 2000);

      // Today must have been invalidated (re-fetched) after a successful
      // confirm — the same cross-domain refresh pattern CaloriesLogController
      // already uses.
      await container.read(todayControllerProvider.future);
      expect(today.fetchCount, greaterThan(todayFetchesBeforeConfirm));
    });
  });

  group('NutritionRecalculationController — 409 stale conflict', () {
    test('a 409 on confirm clears the preview and sets staleConflict, never retries', () async {
      final repo = FakeProfileRepository()
        ..failConfirmWith = const ApiException(message: 'stale', statusCode: 409);
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);
      await notifier.calculate();

      final confirmed = await notifier.confirm();

      expect(confirmed, isFalse);
      final state = container.read(nutritionRecalculationControllerProvider);
      expect(state.staleConflict, isTrue);
      expect(state.preview, isNull, reason: 'a stale preview must never remain confirmable');
      expect(repo.confirmCallCount, 1, reason: 'must not auto-retry the same confirm');
    });

    test('after a 409, calculate() again produces a fresh confirmable preview', () async {
      final repo = FakeProfileRepository()
        ..failConfirmWith = const ApiException(message: 'stale', statusCode: 409);
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);
      await notifier.calculate();
      await notifier.confirm();
      expect(container.read(nutritionRecalculationControllerProvider).staleConflict, isTrue);

      repo.failConfirmWith = null;
      await notifier.calculate();
      expect(container.read(nutritionRecalculationControllerProvider).preview, isNotNull);

      final confirmed = await notifier.confirm();
      expect(confirmed, isTrue);
    });
  });

  group('NutritionRecalculationController — double-submit guards', () {
    test('a second concurrent calculate() while one is in flight is ignored', () async {
      final repo = FakeProfileRepository();
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);

      final first = notifier.calculate();
      final second = notifier.calculate();
      await Future.wait([first, second]);

      expect(repo.calculateCallCount, 1);
    });

    test('a second concurrent confirm() while one is in flight is ignored', () async {
      final repo = FakeProfileRepository();
      final container = await _makeContainer(repo, FakeTodayRepository());
      final notifier = container.read(nutritionRecalculationControllerProvider.notifier);
      notifier.selectGoal(GoalType.health);
      await notifier.calculate();

      final first = notifier.confirm();
      final second = notifier.confirm();
      await Future.wait([first, second]);

      expect(repo.confirmCallCount, 1);
    });
  });
}

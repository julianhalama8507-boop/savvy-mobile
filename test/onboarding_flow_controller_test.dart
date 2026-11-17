import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';

/// SPEC-011C correction pass — new coverage for the CTO review's findings
/// 1 and 2, which are pure `OnboardingFlowController` state-mutation
/// behavior and don't need a network fake: none of the setters exercised
/// here (`setAge`/`setHeightCm`/`setWeightKg`/`setActivityLevel`) make any
/// backend call — they only mutate the draft and write through to the
/// (mocked) local cache.
///
/// A fixed-state stand-in seeds the controller with an already-confirmed
/// baseline directly (bypassing `build()`'s local-cache read, same pattern
/// `test/premium_ready_screen_test.dart` uses for `PremiumReadyScreen`) so these
/// tests can call the real, non-overridden setter methods on it and
/// observe whether the seeded confirmation survives.
class _SeededFlowController extends OnboardingFlowController {
  _SeededFlowController(this._seed);
  final OnboardingFlowState _seed;

  @override
  OnboardingFlowState build() => _seed;
}

const _preview = NutritionBaselinePreview(
  dailyCalories: 2200,
  proteinG: 130,
  carbsG: 250,
  fatG: 65,
  bmr: 1650,
  tdee: 2200,
  clampedToMinimum: false,
  sexAssumptionNote: '',
  bodyProfileUpdatedAt: '2026-01-01T00:00:00+00:00',
);

const _confirmed = ConfirmedBaseline(dailyCalories: 2200, proteinG: 130, carbsG: 250, fatG: 65);

const _confirmedDraft = OnboardingDraft(
  age: 30,
  heightCm: 180,
  weightKg: 75,
  activityLevel: ActivityLevel.moderate,
  goalType: GoalType.health,
  baselinePreview: _preview,
  confirmedBaseline: _confirmed,
);

Future<ProviderContainer> makeSeededContainer(OnboardingFlowState seed) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    onboardingFlowProvider.overrideWith(() => _SeededFlowController(seed)),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('Body-profile changes invalidate an existing confirmed baseline (finding 1, items A-D)', () {
    test('item A — changing age clears preview and confirmation', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.bodyProfile, draft: _confirmedDraft),
      );
      expect(container.read(onboardingFlowProvider).draft.baselineIsConfirmed, isTrue);

      container.read(onboardingFlowProvider.notifier).setAge(31);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.age, 31);
      expect(draft.baselinePreview, isNull);
      expect(draft.confirmedBaseline, isNull);
      expect(draft.baselineIsConfirmed, isFalse);
    });

    test('item B — changing height clears preview and confirmation', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.bodyProfile, draft: _confirmedDraft),
      );

      container.read(onboardingFlowProvider.notifier).setHeightCm(182);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.heightCm, 182);
      expect(draft.baselinePreview, isNull);
      expect(draft.confirmedBaseline, isNull);
    });

    test('item C — changing weight clears preview and confirmation', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.bodyProfile, draft: _confirmedDraft),
      );

      container.read(onboardingFlowProvider.notifier).setWeightKg(80);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.weightKg, 80);
      expect(draft.baselinePreview, isNull);
      expect(draft.confirmedBaseline, isNull);
    });

    test('item D — changing activity level clears preview and confirmation', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.bodyProfile, draft: _confirmedDraft),
      );

      container.read(onboardingFlowProvider.notifier).setActivityLevel(ActivityLevel.sedentary);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.activityLevel, ActivityLevel.sedentary);
      expect(draft.baselinePreview, isNull);
      expect(draft.confirmedBaseline, isNull);
    });

    test('changing the goal also clears preview and confirmation (pre-existing, still correct)', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.nutritionBaseline, draft: _confirmedDraft),
      );

      container.read(onboardingFlowProvider.notifier).setGoalType(GoalType.muscleGain);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.goalType, GoalType.muscleGain);
      expect(draft.baselinePreview, isNull);
      expect(draft.confirmedBaseline, isNull);
    });

    test('a user cannot advance past nutritionBaseline once a body-profile edit invalidated it', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.nutritionBaseline, draft: _confirmedDraft),
      );
      expect(container.read(onboardingFlowProvider).canAdvance, isTrue,
          reason: 'seeded state starts genuinely confirmed');

      container.read(onboardingFlowProvider.notifier).setAge(45);

      expect(
        container.read(onboardingFlowProvider).canAdvance,
        isFalse,
        reason: 'age changed after confirmation — must re-confirm before advancing again',
      );
    });
  });

  group('Cleared numeric body-profile fields become real null (finding 2, item E)', () {
    test('item E — setAge(null) clears the draft value, not just the visible text', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(
          step: OnboardingStep.bodyProfile,
          draft: OnboardingDraft(age: 80),
        ),
      );
      expect(container.read(onboardingFlowProvider).draft.age, 80);

      container.read(onboardingFlowProvider.notifier).setAge(null);

      expect(container.read(onboardingFlowProvider).draft.age, isNull,
          reason: 'a cleared field must become a genuine null, never silently '
              'keep the last valid value the user already deleted');
      expect(container.read(onboardingFlowProvider).draft.bodyProfileValid, isFalse);
    });

    test('setHeightCm(null) clears the draft value', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(
          step: OnboardingStep.bodyProfile,
          draft: OnboardingDraft(heightCm: 180),
        ),
      );

      container.read(onboardingFlowProvider.notifier).setHeightCm(null);

      expect(container.read(onboardingFlowProvider).draft.heightCm, isNull);
    });

    test('setWeightKg(null) clears the draft value', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(
          step: OnboardingStep.bodyProfile,
          draft: OnboardingDraft(weightKg: 75),
        ),
      );

      container.read(onboardingFlowProvider.notifier).setWeightKg(null);

      expect(container.read(onboardingFlowProvider).draft.weightKg, isNull);
    });
  });

  group('Explicit-selection requirements block advancement (finding 3, items F & G)', () {
    test('item F — cannot leave the dietary step without an explicit choice', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.profile, draft: OnboardingDraft()),
      );

      expect(container.read(onboardingFlowProvider).canAdvance, isFalse);

      container.read(onboardingFlowProvider.notifier).setDietaryPreference(DietaryPreference.none);

      expect(
        container.read(onboardingFlowProvider).canAdvance,
        isTrue,
        reason: 'explicitly picking "Alles" (none) is a real, valid choice once made',
      );
    });

    test('item G — cannot calculate a baseline without an explicit goal choice', () async {
      final container = await makeSeededContainer(
        const OnboardingFlowState(step: OnboardingStep.nutritionBaseline, draft: OnboardingDraft()),
      );

      expect(container.read(onboardingFlowProvider).draft.goalInputValid, isFalse);

      container.read(onboardingFlowProvider.notifier).setGoalType(GoalType.organization);

      expect(container.read(onboardingFlowProvider).draft.goalInputValid, isTrue);
    });
  });
}

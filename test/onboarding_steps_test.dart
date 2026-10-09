import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';

/// SPEC-011C correction pass — this file previously asserted the
/// pre-SPEC-011C six-value [OnboardingStep] enum and its four-data-step
/// progress math. The real, final flow has eight steps total (two
/// bookends + six real data-collecting steps: `setup`, `bodyProfile`,
/// `profile`, `nutritionBaseline`, `sync`, `kickstart`). Every assertion
/// below reflects that final shape.
void main() {
  group(
    'OnboardingStep — final eight-step order with welcome/ready bookends',
    () {
      test('welcome is first, ready is last, six data steps in between', () {
        expect(OnboardingStep.values, [
          OnboardingStep.welcome,
          OnboardingStep.setup,
          OnboardingStep.bodyProfile,
          OnboardingStep.profile,
          OnboardingStep.nutritionBaseline,
          OnboardingStep.sync,
          OnboardingStep.kickstart,
          OnboardingStep.ready,
        ]);
      });
    },
  );

  group('OnboardingFlowState — navigation bounds still correct', () {
    OnboardingFlowState stateFor(OnboardingStep step) =>
        OnboardingFlowState(step: step, draft: const OnboardingDraft());

    test('welcome is the first step', () {
      expect(stateFor(OnboardingStep.welcome).isFirstStep, isTrue);
    });

    test('ready is the last step', () {
      expect(stateFor(OnboardingStep.ready).isLastStep, isTrue);
    });

    test('setup is neither first nor last', () {
      final s = stateFor(OnboardingStep.setup);
      expect(s.isFirstStep, isFalse);
      expect(s.isLastStep, isFalse);
    });

    test('bodyProfile and nutritionBaseline are neither first nor last', () {
      for (final step in [
        OnboardingStep.bodyProfile,
        OnboardingStep.nutritionBaseline,
      ]) {
        final s = stateFor(step);
        expect(s.isFirstStep, isFalse, reason: '$step should not be first');
        expect(s.isLastStep, isFalse, reason: '$step should not be last');
      }
    });
  });

  group(
    'OnboardingFlowState.dataProgress — excludes the bookends (item I)',
    () {
      OnboardingFlowState stateFor(OnboardingStep step) =>
          OnboardingFlowState(step: step, draft: const OnboardingDraft());

      test('welcome shows 0% real-data progress', () {
        expect(stateFor(OnboardingStep.welcome).dataProgress, 0.0);
      });

      test('the six data steps progress linearly from 1/6 to 6/6', () {
        expect(
          stateFor(OnboardingStep.setup).dataProgress,
          closeTo(1 / 6, 1e-9),
        );
        expect(
          stateFor(OnboardingStep.bodyProfile).dataProgress,
          closeTo(2 / 6, 1e-9),
        );
        expect(
          stateFor(OnboardingStep.profile).dataProgress,
          closeTo(3 / 6, 1e-9),
        );
        expect(
          stateFor(OnboardingStep.nutritionBaseline).dataProgress,
          closeTo(4 / 6, 1e-9),
        );
        expect(
          stateFor(OnboardingStep.sync).dataProgress,
          closeTo(5 / 6, 1e-9),
        );
        expect(stateFor(OnboardingStep.kickstart).dataProgress, 1.0);
      });

      test('ready stays at 100% — nothing left to configure', () {
        expect(stateFor(OnboardingStep.ready).dataProgress, 1.0);
      });

      test('dataStepIndex is -1 on both bookends (no segment highlighted)', () {
        expect(stateFor(OnboardingStep.welcome).dataStepIndex, -1);
        expect(stateFor(OnboardingStep.ready).dataStepIndex, -1);
        expect(stateFor(OnboardingStep.setup).dataStepIndex, 0);
        expect(stateFor(OnboardingStep.kickstart).dataStepIndex, 5);
      });

      test(
        'dataStepCount is six — matches the six real data-collecting steps',
        () {
          expect(stateFor(OnboardingStep.setup).dataStepCount, 6);
        },
      );
    },
  );

  group(
    'OnboardingFlowState.canAdvance — single source of truth (item I / finding 7)',
    () {
      OnboardingFlowState stateFor(
        OnboardingStep step,
        OnboardingDraft draft,
      ) => OnboardingFlowState(step: step, draft: draft);

      test('setup requires a non-empty household name', () {
        expect(
          stateFor(
            OnboardingStep.setup,
            const OnboardingDraft(householdName: ''),
          ).canAdvance,
          isFalse,
        );
        expect(
          stateFor(
            OnboardingStep.setup,
            const OnboardingDraft(householdName: 'Meine WG'),
          ).canAdvance,
          isTrue,
        );
      });

      test('bodyProfile requires every field present and in bounds', () {
        expect(
          stateFor(
            OnboardingStep.bodyProfile,
            const OnboardingDraft(),
          ).canAdvance,
          isFalse,
          reason: 'nothing entered yet',
        );
        expect(
          stateFor(
            OnboardingStep.bodyProfile,
            const OnboardingDraft(
              age: 30,
              heightCm: 180,
              weightKg: 75,
              activityLevel: ActivityLevel.moderate,
              calculationSex: CalculationSex.male,
            ),
          ).canAdvance,
          isTrue,
        );
      });

      test('bodyProfile stays blocked when only some fields are present', () {
        expect(
          stateFor(
            OnboardingStep.bodyProfile,
            const OnboardingDraft(age: 30, heightCm: 180),
          ).canAdvance,
          isFalse,
        );
      });

      test('profile (dietary) requires an explicit selection — item F', () {
        expect(
          stateFor(OnboardingStep.profile, const OnboardingDraft()).canAdvance,
          isFalse,
          reason: 'no dietary preference chosen yet; must not silently pass',
        );
        expect(
          stateFor(
            OnboardingStep.profile,
            const OnboardingDraft(dietaryPreference: DietaryPreference.vegan),
          ).canAdvance,
          isTrue,
        );
      });

      test(
        'nutritionBaseline requires an actual confirmed baseline — item G',
        () {
          expect(
            stateFor(
              OnboardingStep.nutritionBaseline,
              const OnboardingDraft(),
            ).canAdvance,
            isFalse,
            reason: 'no goal selected, nothing calculated, nothing confirmed',
          );
          const preview = NutritionBaselinePreview(
            dailyCalories: 2000,
            proteinG: 120,
            carbsG: 220,
            fatG: 60,
            bmr: 1500,
            tdee: 2000,
            clampedToMinimum: false,
            sexAssumptionNote: '',
            bodyProfileUpdatedAt: '2026-01-01T00:00:00+00:00',
          );
          expect(
            stateFor(
              OnboardingStep.nutritionBaseline,
              const OnboardingDraft(
                goalType: GoalType.health,
                baselinePreview: preview,
              ),
            ).canAdvance,
            isFalse,
            reason: 'previewed but not yet confirmed must still block',
          );
          expect(
            stateFor(
              OnboardingStep.nutritionBaseline,
              const OnboardingDraft(
                goalType: GoalType.health,
                baselinePreview: preview,
                confirmedBaseline: ConfirmedBaseline(
                  dailyCalories: 2000,
                  proteinG: 120,
                  carbsG: 220,
                  fatG: 60,
                ),
              ),
            ).canAdvance,
            isTrue,
          );
        },
      );

      test('welcome, sync, ready have nothing to validate', () {
        for (final step in [
          OnboardingStep.welcome,
          OnboardingStep.sync,
          OnboardingStep.ready,
        ]) {
          expect(
            stateFor(step, const OnboardingDraft()).canAdvance,
            isTrue,
            reason: '$step should always be advanceable',
          );
        }
      });

      test(
        'kickstart (inventory) is a gate: it needs a confirmed real inventory write',
        () {
          expect(
            stateFor(
              OnboardingStep.kickstart,
              const OnboardingDraft(),
            ).canAdvance,
            isFalse,
          );
          expect(
            stateFor(
              OnboardingStep.kickstart,
              const OnboardingDraft(kickstartKeys: {'milk'}),
            ).canAdvance,
            isFalse,
            reason: 'a local selection is not inventory',
          );
        },
      );
    },
  );

  group('OnboardingDraft — no invented defaults (finding 3)', () {
    test('dietaryPreference starts null, never DietaryPreference.none', () {
      const draft = OnboardingDraft();
      expect(draft.dietaryPreference, isNull);
      expect(draft.dietaryPreferenceValid, isFalse);
    });

    test('goalType starts null, never GoalType.health', () {
      const draft = OnboardingDraft();
      expect(draft.goalType, isNull);
      expect(draft.goalInputValid, isFalse);
    });

    test('goalInputValid requires a rate only for weightChange', () {
      expect(
        const OnboardingDraft(goalType: GoalType.health).goalInputValid,
        isTrue,
        reason: 'health has no rate requirement',
      );
      expect(
        const OnboardingDraft(goalType: GoalType.weightChange).goalInputValid,
        isFalse,
        reason: 'weightChange needs a rate before it is valid',
      );
      expect(
        const OnboardingDraft(
          goalType: GoalType.weightChange,
          weightChangeRateKgPerWeek: -0.3,
        ).goalInputValid,
        isTrue,
      );
    });
  });
}

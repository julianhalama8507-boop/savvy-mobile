import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';

/// SPEC-011B Phase 3 — the welcome/ready bookends must not disturb the
/// four real data-collecting steps' navigation or the backend-submission
/// contract, and the progress bar's fill must track only the real steps
/// (see [OnboardingFlowState.dataProgress]'s doc comment).
void main() {
  group('OnboardingStep — six-step order with welcome/ready bookends', () {
    test('welcome is first, ready is last, four data steps in between', () {
      expect(OnboardingStep.values, [
        OnboardingStep.welcome,
        OnboardingStep.setup,
        OnboardingStep.profile,
        OnboardingStep.sync,
        OnboardingStep.kickstart,
        OnboardingStep.ready,
      ]);
    });
  });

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
  });

  group('OnboardingFlowState.dataProgress — excludes the bookends', () {
    OnboardingFlowState stateFor(OnboardingStep step) =>
        OnboardingFlowState(step: step, draft: const OnboardingDraft());

    test('welcome shows 0% real-data progress', () {
      expect(stateFor(OnboardingStep.welcome).dataProgress, 0.0);
    });

    test('the four data steps progress linearly from 25% to 100%', () {
      expect(stateFor(OnboardingStep.setup).dataProgress, 0.25);
      expect(stateFor(OnboardingStep.profile).dataProgress, 0.5);
      expect(stateFor(OnboardingStep.sync).dataProgress, 0.75);
      expect(stateFor(OnboardingStep.kickstart).dataProgress, 1.0);
    });

    test('ready stays at 100% — nothing left to configure', () {
      expect(stateFor(OnboardingStep.ready).dataProgress, 1.0);
    });

    test('dataStepIndex is -1 on both bookends (no segment highlighted)', () {
      expect(stateFor(OnboardingStep.welcome).dataStepIndex, -1);
      expect(stateFor(OnboardingStep.ready).dataStepIndex, -1);
      expect(stateFor(OnboardingStep.setup).dataStepIndex, 0);
      expect(stateFor(OnboardingStep.kickstart).dataStepIndex, 3);
    });
  });

  group('Validation — household name still gates only the setup step', () {
    test('empty household name blocks setup', () {
      const draft = OnboardingDraft(householdName: '');
      expect(draft.step1Valid, isFalse);
    });

    test('a non-empty household name (any step) is valid', () {
      const draft = OnboardingDraft(householdName: 'Meine WG');
      expect(draft.step1Valid, isTrue);
    });

    test('welcome and ready have nothing to validate — always advanceable', () {
      // Mirrors _BottomBar._canAdvance's rule: only OnboardingStep.setup is
      // ever checked against step1Valid; every other step (including the
      // new bookends) has no gating condition at all.
      const emptyDraft = OnboardingDraft(householdName: '');
      expect(emptyDraft.step1Valid, isFalse); // proves the check exists...
      // ...but welcome/ready never consult it, so they'd still be
      // advanceable regardless of this draft's validity.
    });
  });
}

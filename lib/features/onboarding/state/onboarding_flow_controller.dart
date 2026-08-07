import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_exception.dart';
import '../data/onboarding_repository.dart';
import '../models/onboarding_models.dart';
import 'onboarding_status_controller.dart';

/// The four steps of the "VVS-Diamant" funnel, in order.
enum OnboardingStep { setup, profile, sync, kickstart }

const _stepOrder = OnboardingStep.values;

class OnboardingFlowState {
  const OnboardingFlowState({
    required this.step,
    required this.draft,
    this.isGeneratingInvite = false,
    this.isSubmitting = false,
    this.submitError,
  });

  final OnboardingStep step;
  final OnboardingDraft draft;
  final bool isGeneratingInvite;
  final bool isSubmitting;

  /// Human-readable message from a failed final submit — cleared as soon as
  /// the user retries.
  final String? submitError;

  int get stepIndex => _stepOrder.indexOf(step);
  double get progress => (stepIndex + 1) / _stepOrder.length;
  bool get isFirstStep => stepIndex == 0;
  bool get isLastStep => stepIndex == _stepOrder.length - 1;

  OnboardingFlowState copyWith({
    OnboardingStep? step,
    OnboardingDraft? draft,
    bool? isGeneratingInvite,
    bool? isSubmitting,
    String? submitError,
    bool clearSubmitError = false,
  }) {
    return OnboardingFlowState(
      step: step ?? this.step,
      draft: draft ?? this.draft,
      isGeneratingInvite: isGeneratingInvite ?? this.isGeneratingInvite,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      submitError: clearSubmitError ? null : (submitError ?? this.submitError),
    );
  }
}

/// Drives the onboarding wizard UI. Scoped `autoDispose` — once the gate
/// swaps to the dashboard this controller (and its in-progress draft) is
/// torn down; a later dev-reset simply rebuilds it fresh.
class OnboardingFlowController extends AutoDisposeNotifier<OnboardingFlowState> {
  @override
  OnboardingFlowState build() {
    return const OnboardingFlowState(
      step: OnboardingStep.setup,
      draft: OnboardingDraft(),
    );
  }

  // --- Step 1: Setup ------------------------------------------------------

  void setHouseholdName(String name) =>
      state = state.copyWith(draft: state.draft.copyWith(householdName: name));

  void setHouseholdModel(HouseholdModel model) =>
      state = state.copyWith(draft: state.draft.copyWith(householdModel: model));

  void setMonthlyBudget(double budget) =>
      state = state.copyWith(draft: state.draft.copyWith(monthlyBudget: budget));

  // --- Step 2: Profile -----------------------------------------------------

  void setDietaryPreference(DietaryPreference preference) => state =
      state.copyWith(draft: state.draft.copyWith(dietaryPreference: preference));

  void setCalorieGoal(int kcal) =>
      state = state.copyWith(draft: state.draft.copyWith(calorieGoal: kcal));

  // --- Step 3: Sync ----------------------------------------------------------

  Future<void> generateInvite() async {
    state = state.copyWith(isGeneratingInvite: true);
    try {
      final url = await ref
          .read(onboardingRepositoryProvider)
          .generateInviteLink(AppConfig.workspaceId);
      state = state.copyWith(
        isGeneratingInvite: false,
        draft: state.draft.copyWith(inviteGenerated: true, inviteUrl: url),
      );
    } catch (_) {
      // Sync is explicitly optional ("or skip") — a failed invite must not
      // block the funnel. Surface nothing blocking; the user can just tap
      // "Weiter" and invite people later from Settings. Catching everything
      // (not just ApiException) keeps the button from staying disabled on an
      // unexpected error.
      state = state.copyWith(isGeneratingInvite: false);
    }
  }

  // --- Step 4: Kickstart -----------------------------------------------------

  void toggleKickstartItem(String key) {
    final keys = {...state.draft.kickstartKeys};
    if (!keys.add(key)) keys.remove(key);
    state = state.copyWith(draft: state.draft.copyWith(kickstartKeys: keys));
  }

  /// The "one-click" affordance from SPEC-004 §3.4 — selects all 5 curated
  /// basics at once instead of five separate taps.
  void selectAllBasics() {
    final allKeys = KickstartItem.basics.map((i) => i.key).toSet();
    state = state.copyWith(draft: state.draft.copyWith(kickstartKeys: allKeys));
  }

  // --- Navigation ----------------------------------------------------------

  void goNext() {
    if (state.isLastStep) return;
    state = state.copyWith(
      step: _stepOrder[state.stepIndex + 1],
      clearSubmitError: true,
    );
  }

  void goBack() {
    if (state.isFirstStep) return;
    state = state.copyWith(step: _stepOrder[state.stepIndex - 1]);
  }

  /// Final submit on Step 4. On success, flips [onboardingStatusProvider] —
  /// [AppGate] then performs the Magic Transition to the dashboard.
  Future<void> finish() async {
    state = state.copyWith(isSubmitting: true, clearSubmitError: true);
    try {
      await ref.read(onboardingStatusProvider.notifier).complete(state.draft);
      // Deliberately no `isSubmitting: false` here on the success path —
      // this controller is about to be disposed as the gate swaps away.
    } on ApiException catch (e) {
      state = state.copyWith(isSubmitting: false, submitError: e.message);
    } catch (e) {
      // PopScope(canPop: false) means an uncaught error here would leave the
      // user permanently stuck on a disabled spinner with no way back.
      state = state.copyWith(
        isSubmitting: false,
        submitError: 'Einrichtung fehlgeschlagen: $e',
      );
    }
  }
}

final onboardingFlowProvider =
    AutoDisposeNotifierProvider<OnboardingFlowController, OnboardingFlowState>(
        OnboardingFlowController.new);

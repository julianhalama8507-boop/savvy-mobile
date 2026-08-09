import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/network/api_exception.dart';
import '../data/onboarding_local_cache.dart';
import '../data/onboarding_repository.dart';
import '../models/onboarding_models.dart';
import 'onboarding_status_controller.dart';

/// The onboarding funnel steps, in order.
///
/// SPEC-011B Phase 3: [welcome] and [ready] are pure presentational
/// bookends — they collect and submit nothing themselves, so adding them
/// costs nothing on the backend contract (still exactly one
/// `POST .../complete` call, unchanged, fired from [OnboardingStep.ready]).
/// The four data-collecting steps in between (`setup` through `kickstart`)
/// are untouched — same fields, same validation, same wire format.
enum OnboardingStep { welcome, setup, profile, sync, kickstart, ready }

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

  /// The four steps that actually collect and persist data — excludes the
  /// [OnboardingStep.welcome]/[OnboardingStep.ready] bookends. Used only by
  /// [OnboardingProgressBar] so its fill reflects "how much of the real
  /// setup is done" rather than jumping straight to ~17%/~83% the moment
  /// the cover/finale screens are entered.
  static const _dataSteps = [
    OnboardingStep.setup,
    OnboardingStep.profile,
    OnboardingStep.sync,
    OnboardingStep.kickstart,
  ];

  int get dataStepIndex => _dataSteps.indexOf(step);
  int get dataStepCount => _dataSteps.length;

  /// 0.0 on the welcome cover, 1.0 from the ready screen onward, and the
  /// real fractional progress in between.
  double get dataProgress {
    if (step == OnboardingStep.ready) return 1.0;
    if (dataStepIndex < 0) return 0.0;
    return (dataStepIndex + 1) / dataStepCount;
  }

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
///
/// SPEC-011B Phase 2: every step/draft change is also mirrored into
/// [OnboardingLocalCache] — a local-only UX cache, never authoritative (see
/// that class's doc comment). [build] restores from it as a starting point
/// so a relaunch mid-funnel resumes near where the person left off instead
/// of always restarting at Step 1; the backend's `has_completed_onboarding`
/// gate (checked by [AppGate] before this controller ever exists) remains
/// the only thing that decides whether onboarding is required at all.
class OnboardingFlowController extends AutoDisposeNotifier<OnboardingFlowState> {
  @override
  OnboardingFlowState build() {
    final cached = ref.watch(onboardingLocalCacheProvider).load();
    if (cached != null) {
      return OnboardingFlowState(step: cached.step, draft: cached.draft);
    }
    return const OnboardingFlowState(
      step: OnboardingStep.welcome,
      draft: OnboardingDraft(),
    );
  }

  /// Fire-and-forget write-through to the local resume cache. A cache write
  /// failing (e.g. disk full) must never block or error out the funnel —
  /// it only ever degrades back to "resume at Step 1", which is exactly
  /// today's behaviour without this cache at all.
  void _persist() {
    unawaited(
      ref.read(onboardingLocalCacheProvider).save(state.step, state.draft),
    );
  }

  // --- Step 1: Setup ------------------------------------------------------

  void setHouseholdName(String name) {
    state = state.copyWith(draft: state.draft.copyWith(householdName: name));
    _persist();
  }

  void setHouseholdModel(HouseholdModel model) {
    state = state.copyWith(draft: state.draft.copyWith(householdModel: model));
    _persist();
  }

  void setMonthlyBudget(double budget) {
    state = state.copyWith(draft: state.draft.copyWith(monthlyBudget: budget));
    _persist();
  }

  // --- Step 2: Profile -----------------------------------------------------

  void setDietaryPreference(DietaryPreference preference) {
    state = state.copyWith(
        draft: state.draft.copyWith(dietaryPreference: preference));
    _persist();
  }

  void setCalorieGoal(int kcal) {
    state = state.copyWith(draft: state.draft.copyWith(calorieGoal: kcal));
    _persist();
  }

  // --- Step 3: Sync ----------------------------------------------------------

  Future<void> generateInvite() async {
    state = state.copyWith(isGeneratingInvite: true);
    try {
      final url = await ref
          .read(onboardingRepositoryProvider)
          .generateInviteLink(ref.read(activeWorkspaceIdProvider));
      state = state.copyWith(
        isGeneratingInvite: false,
        draft: state.draft.copyWith(inviteGenerated: true, inviteUrl: url),
      );
      _persist();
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
    _persist();
  }

  /// The "one-click" affordance from SPEC-004 §3.4 — selects all 5 curated
  /// basics at once instead of five separate taps.
  void selectAllBasics() {
    final allKeys = KickstartItem.basics.map((i) => i.key).toSet();
    state = state.copyWith(draft: state.draft.copyWith(kickstartKeys: allKeys));
    _persist();
  }

  // --- Navigation ----------------------------------------------------------

  void goNext() {
    if (state.isLastStep) return;
    state = state.copyWith(
      step: _stepOrder[state.stepIndex + 1],
      clearSubmitError: true,
    );
    _persist();
  }

  void goBack() {
    if (state.isFirstStep) return;
    state = state.copyWith(step: _stepOrder[state.stepIndex - 1]);
    _persist();
  }

  /// Final submit on Step 4. On success, flips [onboardingStatusProvider] —
  /// [AppGate] then performs the Magic Transition to the dashboard.
  Future<void> finish() async {
    state = state.copyWith(isSubmitting: true, clearSubmitError: true);
    try {
      await ref.read(onboardingStatusProvider.notifier).complete(state.draft);
      // Onboarding is now authoritatively done on the backend — the local
      // resume cache has nothing left to resume and must not resurrect a
      // stale draft on a later, unrelated dev-reset or reinstall.
      await ref.read(onboardingLocalCacheProvider).clear();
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

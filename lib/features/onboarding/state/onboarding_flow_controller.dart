import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../../finance/data/finance_repository.dart';
import '../data/onboarding_local_cache.dart';
import '../data/onboarding_prerequisites_repository.dart';
import '../models/onboarding_models.dart';
import 'onboarding_status_controller.dart';

/// The onboarding funnel steps, in order.
///
/// SPEC-011C adds [bodyProfile] and [nutritionBaseline] — the two
/// canonical prerequisites the backend's completion check actually
/// requires that the funnel never collected before. [welcome] and [ready]
/// remain pure presentational bookends. Six steps collect real data
/// (`setup`, `bodyProfile`, `profile`, `nutritionBaseline`, `sync`,
/// `kickstart`); the CTO review flagged stale "four steps"/"six steps"
/// comments and out-of-date tests across the codebase that assumed the
/// pre-SPEC-011C shape — search for `_dataSteps` below and
/// `test/onboarding_steps_test.dart` for the corrected counts.
enum OnboardingStep {
  welcome,
  setup,
  bodyProfile,
  profile,
  nutritionBaseline,
  sync,
  kickstart,
  ready,
}

const _stepOrder = OnboardingStep.values;

class OnboardingFlowState {
  const OnboardingFlowState({
    required this.step,
    required this.draft,
    this.isAdvancing = false,
    this.isCalculatingBaseline = false,
    this.isConfirmingBaseline = false,
    this.isSubmitting = false,
    this.stepError,
    this.submitError,
  });

  final OnboardingStep step;
  final OnboardingDraft draft;

  /// True while `goNext()` is persisting the current step's canonical
  /// record (body profile / dietary profile / budget) to the backend.
  final bool isAdvancing;
  final bool isCalculatingBaseline;
  final bool isConfirmingBaseline;
  final bool isSubmitting;

  /// Error from a failed step persistence (body/dietary profile, budget,
  /// baseline calculate/confirm) — cleared as soon as the user retries.
  /// Advancing to the next step is refused while the current step's
  /// canonical write hasn't actually succeeded.
  ///
  /// Rendered in exactly one place ([OnboardingScreen]'s bottom bar) — the
  /// per-step widgets (`BodyProfileStep`, `NutritionBaselineStep`, ...)
  /// must NOT also render this themselves. An earlier revision did both,
  /// which the CTO review flagged as duplicate error rendering (finding 7)
  /// and a violation of the "Alive" principle's "one clear response per
  /// action" rule.
  final String? stepError;

  /// Error from a failed final `.../complete` submit. Also rendered only
  /// in the bottom bar.
  final String? submitError;

  int get stepIndex => _stepOrder.indexOf(step);
  double get progress => (stepIndex + 1) / _stepOrder.length;
  bool get isFirstStep => stepIndex == 0;
  bool get isLastStep => stepIndex == _stepOrder.length - 1;

  /// The real data-collecting steps — excludes the [OnboardingStep.welcome]/
  /// [OnboardingStep.ready] bookends. Six entries, matching the six
  /// real steps enumerated on [OnboardingStep]'s doc comment. Used only by
  /// [OnboardingProgressBar].
  static const _dataSteps = [
    OnboardingStep.setup,
    OnboardingStep.bodyProfile,
    OnboardingStep.profile,
    OnboardingStep.nutritionBaseline,
    OnboardingStep.sync,
    OnboardingStep.kickstart,
  ];

  int get dataStepIndex => _dataSteps.indexOf(step);
  int get dataStepCount => _dataSteps.length;

  double get dataProgress {
    if (step == OnboardingStep.ready) return 1.0;
    if (dataStepIndex < 0) return 0.0;
    return (dataStepIndex + 1) / dataStepCount;
  }

  /// Whether the current step's own validity condition is met — the
  /// single source of truth both [OnboardingFlowController.goNext] (as a
  /// hard guard against advancing with an invalid/unsaved step) and
  /// `_BottomBar._canAdvance` in `onboarding_screen.dart` (for button
  /// enablement) read from. Previously these were two independently
  /// maintained switch statements that could silently drift apart (CTO
  /// finding 7); now there is exactly one.
  bool get canAdvance {
    switch (step) {
      case OnboardingStep.setup:
        return draft.step1Valid;
      case OnboardingStep.bodyProfile:
        return draft.bodyProfileValid;
      case OnboardingStep.profile:
        return draft.dietaryPreferenceValid;
      case OnboardingStep.nutritionBaseline:
        return draft.baselineIsConfirmed;
      case OnboardingStep.welcome:
      case OnboardingStep.sync:
      case OnboardingStep.kickstart:
      case OnboardingStep.ready:
        return true;
    }
  }

  OnboardingFlowState copyWith({
    OnboardingStep? step,
    OnboardingDraft? draft,
    bool? isAdvancing,
    bool? isCalculatingBaseline,
    bool? isConfirmingBaseline,
    bool? isSubmitting,
    String? stepError,
    bool clearStepError = false,
    String? submitError,
    bool clearSubmitError = false,
  }) {
    return OnboardingFlowState(
      step: step ?? this.step,
      draft: draft ?? this.draft,
      isAdvancing: isAdvancing ?? this.isAdvancing,
      isCalculatingBaseline:
          isCalculatingBaseline ?? this.isCalculatingBaseline,
      isConfirmingBaseline: isConfirmingBaseline ?? this.isConfirmingBaseline,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      stepError: clearStepError ? null : (stepError ?? this.stepError),
      submitError: clearSubmitError ? null : (submitError ?? this.submitError),
    );
  }
}

/// Drives the onboarding wizard UI. Scoped `autoDispose` — once the gate
/// swaps to the dashboard this controller (and its in-progress draft) is
/// torn down.
///
/// SPEC-011C: every step that owns a canonical backend record now
/// persists it for real, synchronously with "Weiter" (setup → budget,
/// bodyProfile → body profile, profile → dietary profile), and the
/// nutrition-baseline step gates on an explicit confirm before it can be
/// left. `finish()` calls the bodyless completion endpoint only once every
/// prerequisite is already known-persisted — it never marks onboarding
/// complete locally, and never advances past a step whose write failed.
///
/// SPEC-011C correction pass (CTO review) — three additional invariants
/// this class now enforces:
///  1. Any change to age/height/weight/activity-level (body-profile
///     inputs the backend calculation actually reads) invalidates any
///     existing baseline preview/confirmation — a stale confirmed
///     baseline can never survive a change to the inputs it was computed
///     from (findings 1).
///  2. Clearing a numeric body-profile field produces a real `null` in the
///     draft, never a silently-preserved old value (finding 2).
///  3. Every step transition — forward *and backward* — keeps the local
///     resume cache in sync (finding 4); `goBack()` previously did not.
class OnboardingFlowController
    extends AutoDisposeNotifier<OnboardingFlowState> {
  @override
  OnboardingFlowState build() {
    // SPEC-028: fires exactly once per flow entry — this `build()` runs
    // once per genuine (re-)creation of this autoDispose controller, i.e.
    // once each time the user actually enters onboarding (fresh or
    // resumed from cache), never on a rebuild of an already-live instance.
    analytics.capture(const OnboardingStarted());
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
  /// failing (e.g. disk full) must never block or error out the funnel.
  void _persistCache() {
    unawaited(
      ref.read(onboardingLocalCacheProvider).save(state.step, state.draft),
    );
  }

  String get _workspaceId => ref.read(activeWorkspaceIdProvider);

  // --- Step: Setup (household + budget) ------------------------------------

  void setHouseholdName(String name) {
    state = state.copyWith(draft: state.draft.copyWith(householdName: name));
    _persistCache();
  }

  void setHouseholdModel(HouseholdModel model) {
    state = state.copyWith(draft: state.draft.copyWith(householdModel: model));
    _persistCache();
  }

  void setMonthlyBudget(double budget) {
    state = state.copyWith(draft: state.draft.copyWith(monthlyBudget: budget));
    _persistCache();
  }

  // --- Step: Body profile ---------------------------------------------------
  //
  // SPEC-011C correction: every setter here now (a) accepts a nullable
  // value so a cleared field becomes a real `null` in the draft rather
  // than silently keeping a stale valid one (CTO finding 2), and (b)
  // invalidates any existing baseline preview/confirmation, since all
  // four of these fields are exactly the inputs
  // `savvy.domain.nutrition.calculator.calculate_baseline` reads (CTO
  // finding 1). A previously confirmed baseline must never survive a
  // change to the body profile it was calculated from.

  void setAge(int? age) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        age: age,
        clearAge: age == null,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  void setHeightCm(double? heightCm) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        heightCm: heightCm,
        clearHeightCm: heightCm == null,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  void setWeightKg(double? weightKg) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        weightKg: weightKg,
        clearWeightKg: weightKg == null,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  void setActivityLevel(ActivityLevel? level) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        activityLevel: level,
        clearActivityLevel: level == null,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  // --- Step: Dietary profile -------------------------------------------------

  void setDietaryPreference(DietaryPreference preference) {
    state = state.copyWith(
      draft: state.draft.copyWith(dietaryPreference: preference),
    );
    _persistCache();
  }

  // --- Step: Nutrition baseline ----------------------------------------------

  void setGoalType(GoalType goal) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        goalType: goal,
        // Only `weightChange` ever needs a rate — switching away from it
        // must drop any previously-entered rate, or a stale value could
        // get sent alongside a goal type the backend's own model validator
        // (`NutritionBaselineConfirmRequest`) rejects it for.
        clearWeightChangeRate: goal != GoalType.weightChange,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  void setWeightChangeRate(double ratePerWeek) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        weightChangeRateKgPerWeek: ratePerWeek,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  /// Requests a fresh preview from the backend. Never invents calories or
  /// macros client-side — the response is displayed exactly as returned.
  Future<void> calculateBaseline() async {
    if (!state.draft.goalInputValid) return;
    state = state.copyWith(isCalculatingBaseline: true, clearStepError: true);
    try {
      final preview = await ref
          .read(onboardingPrerequisitesRepositoryProvider)
          .calculateBaseline(
            goalType: state.draft.goalType!,
            weightChangeRateKgPerWeek: state.draft.weightChangeRateKgPerWeek,
          );
      state = state.copyWith(
        isCalculatingBaseline: false,
        draft: state.draft.copyWith(
          baselinePreview: preview,
          clearConfirmedBaseline: true,
        ),
      );
    } on ApiException catch (e) {
      state = state.copyWith(
        isCalculatingBaseline: false,
        stepError: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isCalculatingBaseline: false,
        stepError: 'Berechnung fehlgeschlagen: $e',
      );
    }
  }

  /// The user has reviewed the preview and explicitly confirms it. Only
  /// ever sends figures the preview step actually displayed.
  Future<void> confirmBaseline() async {
    final preview = state.draft.baselinePreview;
    if (preview == null || state.draft.goalType == null) return;
    state = state.copyWith(isConfirmingBaseline: true, clearStepError: true);
    try {
      final confirmed = await ref
          .read(onboardingPrerequisitesRepositoryProvider)
          .confirmBaseline(
            preview: preview,
            goalType: state.draft.goalType!,
            weightChangeRateKgPerWeek: state.draft.weightChangeRateKgPerWeek,
          );
      state = state.copyWith(
        isConfirmingBaseline: false,
        draft: state.draft.copyWith(confirmedBaseline: confirmed),
      );
      _persistCache();
    } on ApiException catch (e) {
      state = state.copyWith(isConfirmingBaseline: false, stepError: e.message);
    } catch (e) {
      state = state.copyWith(
        isConfirmingBaseline: false,
        stepError: 'Bestätigung fehlgeschlagen: $e',
      );
    }
  }

  // --- Step: Sync (invite) ----------------------------------------------------
  //
  // SPEC-011F: no invite/redemption domain exists end to end (see
  // OnboardingRepository's class doc comment) — there is no method here to
  // call, and SyncStep no longer offers an action that would need one.

  // --- Step: Kickstart ---------------------------------------------------------

  void toggleKickstartItem(String key) {
    final keys = {...state.draft.kickstartKeys};
    if (!keys.add(key)) keys.remove(key);
    state = state.copyWith(draft: state.draft.copyWith(kickstartKeys: keys));
    _persistCache();
  }

  void selectAllBasics() {
    final allKeys = KickstartItem.basics.map((i) => i.key).toSet();
    state = state.copyWith(draft: state.draft.copyWith(kickstartKeys: allKeys));
    _persistCache();
  }

  // --- Navigation ----------------------------------------------------------

  /// Persists the canonical record owned by the step being left, if any.
  /// Returns `false` (and sets `stepError`) on failure — the caller must
  /// not advance in that case. Never marks anything complete locally.
  Future<bool> _persistCurrentStepIfNeeded() async {
    switch (state.step) {
      case OnboardingStep.setup:
        state = state.copyWith(isAdvancing: true, clearStepError: true);
        try {
          await ref
              .read(financeRepositoryProvider)
              .updateBudget(_workspaceId, state.draft.monthlyBudget);
          state = state.copyWith(isAdvancing: false);
          return true;
        } on ApiException catch (e) {
          state = state.copyWith(isAdvancing: false, stepError: e.message);
          return false;
        } catch (e) {
          state = state.copyWith(
            isAdvancing: false,
            stepError: 'Budget konnte nicht gespeichert werden: $e',
          );
          return false;
        }
      case OnboardingStep.bodyProfile:
        state = state.copyWith(isAdvancing: true, clearStepError: true);
        try {
          await ref
              .read(onboardingPrerequisitesRepositoryProvider)
              .saveBodyProfile(
                age: state.draft.age!,
                heightCm: state.draft.heightCm!,
                weightKg: state.draft.weightKg!,
                activityLevel: state.draft.activityLevel!,
              );
          state = state.copyWith(isAdvancing: false);
          return true;
        } on ApiException catch (e) {
          state = state.copyWith(isAdvancing: false, stepError: e.message);
          return false;
        } catch (e) {
          state = state.copyWith(
            isAdvancing: false,
            stepError: 'Körperprofil konnte nicht gespeichert werden: $e',
          );
          return false;
        }
      case OnboardingStep.profile:
        state = state.copyWith(isAdvancing: true, clearStepError: true);
        try {
          await ref
              .read(onboardingPrerequisitesRepositoryProvider)
              .saveDietaryProfile(state.draft.dietaryPreference!);
          state = state.copyWith(isAdvancing: false);
          return true;
        } on ApiException catch (e) {
          state = state.copyWith(isAdvancing: false, stepError: e.message);
          return false;
        } catch (e) {
          state = state.copyWith(
            isAdvancing: false,
            stepError: 'Ernährungsprofil konnte nicht gespeichert werden: $e',
          );
          return false;
        }
      case OnboardingStep.welcome:
      case OnboardingStep
          .nutritionBaseline: // persisted via confirmBaseline(), not here
      case OnboardingStep.sync:
      case OnboardingStep.kickstart:
      case OnboardingStep.ready:
        return true;
    }
  }

  Future<void> goNext() async {
    if (state.isLastStep || state.isAdvancing) return;
    if (!state.canAdvance) return;

    final persisted = await _persistCurrentStepIfNeeded();
    if (!persisted) return; // stepError already set; stay on this step.

    state = state.copyWith(
      step: _stepOrder[state.stepIndex + 1],
      clearStepError: true,
      clearSubmitError: true,
    );
    _persistCache();
  }

  /// CTO finding 4: this previously did not write through to the local
  /// resume cache at all — a user who navigated forward, then back, then
  /// closed the app could resume at a step further along than they
  /// actually were. Every step transition, forward or backward, now keeps
  /// the cache in sync.
  void goBack() {
    if (state.isFirstStep) return;
    state = state.copyWith(
      step: _stepOrder[state.stepIndex - 1],
      clearStepError: true,
    );
    _persistCache();
  }

  /// Final submit from the Ready screen. Calls the bodyless completion
  /// endpoint, which itself verifies every canonical prerequisite exists —
  /// this never assumes success and never flips local onboarding state
  /// unless the backend call actually succeeds.
  Future<void> finish() async {
    state = state.copyWith(isSubmitting: true, clearSubmitError: true);
    try {
      await ref.read(onboardingStatusProvider.notifier).complete(_workspaceId);
      await ref.read(onboardingLocalCacheProvider).clear();
      // Deliberately no `isSubmitting: false` here on the success path —
      // this controller is about to be disposed as the gate swaps away.
    } on ApiException catch (e) {
      // SPEC-028: final submit is a deliberate, meaningful user action —
      // see RecoverableErrorEvent.forFlow's doc comment for why only
      // genuine infrastructure failures (never a 4xx prerequisite-missing
      // response) ever actually emit anything here.
      final event = RecoverableErrorEvent.forFlow(RecoverableErrorFlow.onboarding, e);
      if (event != null) analytics.capture(event);
      state = state.copyWith(isSubmitting: false, submitError: e.message);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        submitError: 'Einrichtung fehlgeschlagen: $e',
      );
    }
  }
}

final onboardingFlowProvider =
    AutoDisposeNotifierProvider<OnboardingFlowController, OnboardingFlowState>(
      OnboardingFlowController.new,
    );

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../../finance/data/finance_repository.dart';
import '../../household/data/household_repository.dart';
import '../../household/models/household_models.dart' show HouseholdMode;
import '../../profile/data/profile_repository.dart';
import '../data/onboarding_local_cache.dart';
import '../data/onboarding_prerequisites_repository.dart';
import '../data/onboarding_repository.dart';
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
    this.isSyncingExperienceProfile = false,
    this.stepError,
    this.submitError,
    this.submitNeedsInventory = false,
    this.invitation = const HouseholdInvitationState(),
  });

  final OnboardingStep step;
  final OnboardingDraft draft;

  /// POL-57 — transient invite-code sub-flow state. Deliberately not part
  /// of [draft] / the local resume cache — see [HouseholdInvitationState]'s
  /// doc comment.
  final HouseholdInvitationState invitation;

  /// True while [OnboardingFlowController.syncExperienceProfileFromServer]
  /// is in flight.
  final bool isSyncingExperienceProfile;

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
  /// Rendered once per Premium Onboarding V2 screen that performs a canonical
  /// write (e.g. the body-profile / baseline screens in `nutrition_screens.dart`)
  /// — a screen must not render it in two places. (The V1 multi-step screen that
  /// used to render it in a shared bottom bar has been removed; the CTO review
  /// finding 7 about duplicate error rendering still applies.)
  final String? stepError;

  /// Error from a failed final `.../complete` submit. Rendered by the V2
  /// `PremiumReadyScreen`.
  final String? submitError;

  /// The backend refused the completion because the active workspace holds no
  /// real inventory item yet (`missing_steps` contains `inventory_item`). The
  /// onboarding UI routes the user back to the Inventory step.
  final bool submitNeedsInventory;

  int get stepIndex => _stepOrder.indexOf(step);
  double get progress => (stepIndex + 1) / _stepOrder.length;
  bool get isFirstStep => stepIndex == 0;
  bool get isLastStep => stepIndex == _stepOrder.length - 1;

  /// The real data-collecting steps — excludes the [OnboardingStep.welcome]/
  /// [OnboardingStep.ready] bookends. Six entries, matching the six
  /// real steps enumerated on [OnboardingStep]'s doc comment. Only read by
  /// [dataStepIndex]/[dataStepCount]/[dataProgress], which had a single UI
  /// consumer (the removed V1 `OnboardingProgressBar`); today only tests use
  /// them.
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
      case OnboardingStep.kickstart:
        // Signed beta rule: onboarding cannot move past the Inventory step
        // until a REAL inventory item has been persisted server-side. A local
        // checkbox selection never satisfies it - only
        // [InventoryGenesisStatus.completed], which is set exclusively after a
        // confirmed write, does.
        return draft.inventoryGenesisStatus == InventoryGenesisStatus.completed;
      case OnboardingStep.welcome:
      case OnboardingStep.sync:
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
    bool? isSyncingExperienceProfile,
    String? stepError,
    bool clearStepError = false,
    String? submitError,
    bool clearSubmitError = false,
    bool? submitNeedsInventory,
    HouseholdInvitationState? invitation,
  }) {
    return OnboardingFlowState(
      step: step ?? this.step,
      draft: draft ?? this.draft,
      isAdvancing: isAdvancing ?? this.isAdvancing,
      isCalculatingBaseline:
          isCalculatingBaseline ?? this.isCalculatingBaseline,
      isConfirmingBaseline: isConfirmingBaseline ?? this.isConfirmingBaseline,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      isSyncingExperienceProfile:
          isSyncingExperienceProfile ?? this.isSyncingExperienceProfile,
      stepError: clearStepError ? null : (stepError ?? this.stepError),
      submitError: clearSubmitError ? null : (submitError ?? this.submitError),
      submitNeedsInventory:
          clearSubmitError
              ? false
              : (submitNeedsInventory ?? this.submitNeedsInventory),
      invitation: invitation ?? this.invitation,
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
    final initial =
        cached != null
            ? OnboardingFlowState(step: cached.step, draft: cached.draft)
            : const OnboardingFlowState(
              step: OnboardingStep.welcome,
              draft: OnboardingDraft(),
            );

    // POL-57 resume lifecycle: characterVariant/primaryGoal/
    // nutritionPersonalizationEnabled are deliberately never part of the
    // local cache (see OnboardingDraft.toJson's doc comment) — this is
    // therefore the ONLY place that restores them after a cold start /
    // relaunch, and it must run automatically, not only when some later
    // screen happens to call it manually. Scheduled via `Future.microtask`
    // rather than called inline: Riverpod forbids writing to `state` from
    // inside `build()` itself (the notifier isn't "mounted" yet); a
    // microtask runs immediately after `build()` returns, once it is.
    // `unawaited` matches this class's existing `_persistCache()` pattern
    // for deliberate fire-and-forget work — a slow/failed sync must not
    // block the synchronous initial paint of the onboarding funnel.
    unawaited(Future.microtask(syncExperienceProfileFromServer));

    return initial;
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

  /// POL-57: `null` represents an explicit "Noch nicht festlegen" skip —
  /// this never writes a fake default, and never itself calls the backend
  /// (the actual `PATCH .../budget` write only happens in
  /// [_persistCurrentStepIfNeeded]/[commitBudgetIfNeeded], and only when a
  /// real value is present — see those methods).
  void setMonthlyBudget(double? budget) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        monthlyBudget: budget,
        clearMonthlyBudget: budget == null,
      ),
    );
    _persistCache();
  }

  /// POL-57 budget orchestration. Two rules, both required by the approved
  /// contract:
  ///
  ///  1. A skipped budget (`monthlyBudget == null`) writes NOTHING — not
  ///     even a `0` — to the backend. `Workspace.monthly_budget`'s own
  ///     `server_default` of `0` already means "not configured"; this
  ///     method must never manufacture that value itself.
  ///  2. A user who joined an EXISTING shared workspace
  ///     (`householdJoinChoice == joinExisting`) never has their budget
  ///     write reach the backend either — that workspace's budget is
  ///     authoritative and was very possibly set by someone else already;
  ///     onboarding must not silently overwrite it. (The later UI is
  ///     responsible for not even offering a budget input in that case —
  ///     this is the state-layer half of that guarantee.)
  ///
  /// Returns `true` (nothing to do, or the write succeeded) or `false` (the
  /// write failed — `stepError` is set, caller must not advance).
  Future<bool> commitBudgetIfNeeded() async {
    if (state.draft.householdJoinChoice == HouseholdJoinChoice.joinExisting) {
      return true;
    }
    final budget = state.draft.monthlyBudget;
    if (budget == null) return true;
    try {
      await ref
          .read(financeRepositoryProvider)
          .updateBudget(_workspaceId, budget);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(stepError: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(
        stepError: 'Budget konnte nicht gespeichert werden: $e',
      );
      return false;
    }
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

  /// POL-57 pre-beta pass — calculator-only physiological input (see
  /// [CalculationSex]'s doc comment). Same invalidation shape as the other
  /// three body-profile setters above: changing it invalidates any
  /// existing preview/confirmation, since it is a real input to
  /// `calculate_baseline` on the backend.
  void setCalculationSex(CalculationSex? sex) {
    state = state.copyWith(
      draft: state.draft.copyWith(
        calculationSex: sex,
        clearCalculationSex: sex == null,
        clearBaselinePreview: true,
        clearConfirmedBaseline: true,
      ),
    );
    _persistCache();
  }

  /// POL-57 Phase 5 — the Premium Onboarding V2 Body Profile screen's
  /// explicit commit point (`PUT /users/me/body-profile`), mirroring
  /// [commitDietaryProfileIfNeeded]'s shape. Required because
  /// [calculateBaseline] reads age/height/weight/activity back from the
  /// ALREADY-SAVED server-side body profile, not from this draft directly
  /// — see [OnboardingPrerequisitesRepository.calculateBaseline]'s doc
  /// comment.
  Future<bool> commitBodyProfileIfNeeded() async {
    if (!state.draft.bodyProfileValid) return false;
    state = state.copyWith(isAdvancing: true, clearStepError: true);
    try {
      await ref
          .read(onboardingPrerequisitesRepositoryProvider)
          .saveBodyProfile(
            age: state.draft.age!,
            heightCm: state.draft.heightCm!,
            weightKg: state.draft.weightKg!,
            activityLevel: state.draft.activityLevel!,
            calculationSex: state.draft.calculationSex!,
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

  /// POL-57: `true` only once the experience profile explicitly says
  /// nutrition personalization is wanted. `null` (not asked yet) and
  /// `false` (declined) both read as "not required" — [calculateBaseline]/
  /// [confirmBaseline] refuse to run in either case (see their guards), so
  /// a declined user is never asked for body measurements or shown a
  /// fabricated calorie target.
  bool get requiresNutritionBaseline =>
      state.draft.nutritionPersonalizationEnabled == true;

  /// Requests a fresh preview from the backend. Never invents calories or
  /// macros client-side — the response is displayed exactly as returned.
  ///
  /// POL-57: a no-op unless nutrition personalization is EXPLICITLY
  /// `true`. This is a strict tri-state check (`!= true`), not merely
  /// `!= false` — `null` (not answered yet) must never be treated as
  /// implicit consent, exactly like `false` (declined). Only an explicit,
  /// affirmative choice may ever trigger a baseline calculation, even if
  /// this were called by mistake.
  Future<void> calculateBaseline() async {
    if (!state.draft.goalInputValid) return;
    if (state.draft.nutritionPersonalizationEnabled != true) return;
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
          // A fresh preview invalidates any adjustment the user had
          // dialed in against the PREVIOUS preview — starting back at 0
          // is the only value guaranteed to still be safe/meaningful.
          calorieAdjustmentKcal: 0,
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

  /// POL-57 pre-beta pass — "Dein Kalorienziel"'s -50/+50 controls.
  /// Purely local display arithmetic (adding/subtracting a fixed step to
  /// an already-calculated integer is not a macro formula) — the actual
  /// macro recalculation for the adjusted target happens server-side in
  /// [confirmBaseline], never here. Clamped to the same [-500, +500]
  /// bounds the backend enforces, so the UI can never let a user dial in
  /// a value the confirm call would just reject.
  static const int calorieAdjustmentStepKcal = 50;
  static const int maxCalorieAdjustmentMagnitudeKcal = 500;

  void adjustCalorieTarget(int deltaKcal) {
    final preview = state.draft.baselinePreview;
    if (preview == null) return;
    final next = (state.draft.calorieAdjustmentKcal + deltaKcal).clamp(
      -maxCalorieAdjustmentMagnitudeKcal,
      maxCalorieAdjustmentMagnitudeKcal,
    );
    state = state.copyWith(
      draft: state.draft.copyWith(calorieAdjustmentKcal: next),
    );
  }

  /// The user has reviewed the preview and explicitly confirms it. Only
  /// ever sends figures the preview step actually displayed.
  ///
  /// POL-57: a no-op unless nutrition personalization is EXPLICITLY
  /// `true` — mirrors [calculateBaseline]'s strict `!= true` guard; neither
  /// `null` (not answered yet) nor `false` (declined) may ever persist a
  /// baseline.
  Future<void> confirmBaseline() async {
    final preview = state.draft.baselinePreview;
    if (preview == null || state.draft.goalType == null) return;
    if (state.draft.nutritionPersonalizationEnabled != true) return;
    state = state.copyWith(isConfirmingBaseline: true, clearStepError: true);
    try {
      final confirmed = await ref
          .read(onboardingPrerequisitesRepositoryProvider)
          .confirmBaseline(
            preview: preview,
            goalType: state.draft.goalType!,
            weightChangeRateKgPerWeek: state.draft.weightChangeRateKgPerWeek,
            calorieAdjustmentKcal: state.draft.calorieAdjustmentKcal,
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

  // --- POL-57: Experience profile (companion / primary goal / nutrition gate) -
  //
  // Unlike the legacy steps above, each of these three persists to the
  // canonical `PATCH /users/me/experience-profile` endpoint IMMEDIATELY on
  // selection — there is no corresponding entry in [OnboardingStep] yet
  // (that is later-phase UI work), and the endpoint's own partial-merge
  // semantics make "persist as soon as chosen" both safe and correct: an
  // explicit `false` for nutrition personalization is sent as a real value,
  // never dropped, and an omitted field on any one call never disturbs an
  // already-chosen field. The local [OnboardingDraft] mirror is updated
  // from the backend's own response, never optimistically — the backend
  // remains canonical throughout.

  Future<void> setCharacterVariant(CharacterVariant variant) async {
    state = state.copyWith(clearStepError: true);
    try {
      final profile = await ref
          .read(profileRepositoryProvider)
          .patchExperienceProfile(characterVariant: variant);
      state = state.copyWith(
        draft: state.draft.copyWith(characterVariant: profile.characterVariant),
      );
      _persistCache();
    } on ApiException catch (e) {
      state = state.copyWith(stepError: e.message);
    } catch (e) {
      state = state.copyWith(
        stepError: 'Auswahl konnte nicht gespeichert werden: $e',
      );
    }
  }

  Future<void> setPrimaryGoal(PrimaryGoal goal) async {
    state = state.copyWith(clearStepError: true);
    try {
      final profile = await ref
          .read(profileRepositoryProvider)
          .patchExperienceProfile(primaryGoal: goal);
      state = state.copyWith(
        draft: state.draft.copyWith(primaryGoal: profile.primaryGoal),
      );
      _persistCache();
    } on ApiException catch (e) {
      state = state.copyWith(stepError: e.message);
    } catch (e) {
      state = state.copyWith(
        stepError: 'Auswahl konnte nicht gespeichert werden: $e',
      );
    }
  }

  /// [enabled] is sent as-is, including an explicit `false` for "declined"
  /// — see [ProfileRepository.patchExperienceProfile]'s doc comment for why
  /// that survives serialization rather than being treated as "omitted".
  Future<void> setNutritionPersonalizationEnabled(bool enabled) async {
    state = state.copyWith(clearStepError: true);
    try {
      final profile = await ref
          .read(profileRepositoryProvider)
          .patchExperienceProfile(nutritionPersonalizationEnabled: enabled);
      state = state.copyWith(
        draft: state.draft.copyWith(
          nutritionPersonalizationEnabled:
              profile.nutritionPersonalizationEnabled,
          // A user switching from "enabled" to "declined" must not leave a
          // stale preview/confirmation behind for a baseline the flow can
          // no longer request.
          clearBaselinePreview: !enabled,
          clearConfirmedBaseline: !enabled,
        ),
      );
      _persistCache();
    } on ApiException catch (e) {
      state = state.copyWith(stepError: e.message);
    } catch (e) {
      state = state.copyWith(
        stepError: 'Auswahl konnte nicht gespeichert werden: $e',
      );
    }
  }

  /// POL-57 resume rule: the experience profile is canonically owned by the
  /// backend and is deliberately never cached locally (see
  /// [OnboardingDraft.toJson]'s doc comment) — a relaunch, or a login on
  /// another device, must see the server's current truth, never a stale or
  /// simply-absent local copy. Call this once when entering the
  /// experience-profile screens; a 404 (nothing chosen yet anywhere) is a
  /// legitimate, truthful "leave the draft at null", not an error.
  Future<void> syncExperienceProfileFromServer() async {
    state = state.copyWith(
      isSyncingExperienceProfile: true,
      clearStepError: true,
    );
    try {
      final profile =
          await ref.read(profileRepositoryProvider).getExperienceProfile();
      state = state.copyWith(
        isSyncingExperienceProfile: false,
        draft: state.draft.copyWith(
          characterVariant: profile?.characterVariant,
          clearCharacterVariant: profile?.characterVariant == null,
          primaryGoal: profile?.primaryGoal,
          clearPrimaryGoal: profile?.primaryGoal == null,
          nutritionPersonalizationEnabled:
              profile?.nutritionPersonalizationEnabled,
          clearNutritionPersonalizationEnabled:
              profile?.nutritionPersonalizationEnabled == null,
        ),
      );
    } on ApiException catch (e) {
      state = state.copyWith(
        isSyncingExperienceProfile: false,
        stepError: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isSyncingExperienceProfile: false,
        stepError: 'Profil konnte nicht geladen werden: $e',
      );
    }
  }

  // --- POL-57: Household Reality (solo / create shared / join existing) ------
  //
  // CANONICAL MODE ADAPTER (verified, documented here for Phase 4 — do not
  // add a new enum or backend mode for this):
  //
  //   [HouseholdJoinChoice] (this file) — the onboarding screen's own
  //   3-way UI choice (`solo` / `createShared` / `joinExisting`). Purely
  //   local orchestration state; the backend has no matching concept.
  //
  //   [HouseholdModel] (`onboarding_models.dart`: `single`/`pair`/`wg`) —
  //   the OLD, pre-POL-57 onboarding household-composition picker. It is
  //   NEVER sent to any backend endpoint (see `ready_step.dart`'s class
  //   doc comment: "Household name/model are never sent to any backend
  //   endpoint by this SPEC") — local-only UI state for the legacy wizard.
  //   Distinct from, and NOT the adapter target for, `createShared` below.
  //
  //   `HouseholdMode` (`lib/features/household/models/household_models.dart`:
  //   `single`/`shared`) — the REAL, already-shipped, canonical backend
  //   enum. This is the one and only existing mode concept Phase 4 must
  //   write to.
  //
  // So: when Phase 4 builds the actual "Neuen gemeinsamen Haushalt
  // starten" screen, turning a `HouseholdJoinChoice.createShared` local
  // selection into canonical backend truth is exactly one existing call,
  // already implemented, already tested (SPEC-005/SPEC-014A):
  //
  //   await ref.read(householdRepositoryProvider)
  //       .setMode(workspaceId, HouseholdMode.shared);
  //   // -> PATCH /household/{workspace_id}  { "mode": "shared" }
  //
  // No new endpoint, no new model, no new enum — `HouseholdRepository.
  // setMode` (already used elsewhere, e.g. the existing Household screen)
  // is the entire adapter.

  /// Records the onboarding screen's choice. `solo`/`createShared` need no
  /// network call here — `single` is already the workspace's default mode,
  /// and turning `createShared` into a real `HouseholdMode.shared` write
  /// (see the canonical-adapter note above) is later-phase UI work once
  /// the screen collecting a household name exists. `joinExisting` alone
  /// is followed by the invitation sub-flow below.
  void chooseHouseholdJoin(HouseholdJoinChoice choice) {
    state = state.copyWith(
      draft: state.draft.copyWith(householdJoinChoice: choice),
    );
    _persistCache();
  }

  /// POL-57 Phase 5 — the Premium Onboarding V2 Household Reality screen's
  /// entry point: records the choice AND, for [HouseholdJoinChoice
  /// .createShared], performs the real canonical write that choice
  /// requires — exactly the "one existing call, already implemented,
  /// already tested" adapter documented above [chooseHouseholdJoin].
  /// [HouseholdJoinChoice.solo] needs no network call (`single` is already
  /// the workspace's default mode). [HouseholdJoinChoice.joinExisting]
  /// must never be passed here — that path is driven entirely by
  /// [previewInvitation]/[acceptPreviewedInvitation], which already set
  /// `householdJoinChoice` themselves only on a real, backend-confirmed
  /// join.
  ///
  /// Returns `false` (with `stepError` set) if the `createShared` write
  /// fails — the caller must not advance past the screen in that case.
  Future<bool> confirmHouseholdReality(HouseholdJoinChoice choice) async {
    assert(
      choice != HouseholdJoinChoice.joinExisting,
      'joinExisting must go through previewInvitation/acceptPreviewedInvitation, '
      'never confirmHouseholdReality',
    );
    if (choice == HouseholdJoinChoice.createShared) {
      state = state.copyWith(isAdvancing: true, clearStepError: true);
      try {
        await ref
            .read(householdRepositoryProvider)
            .setMode(_workspaceId, HouseholdMode.shared);
      } on ApiException catch (e) {
        state = state.copyWith(isAdvancing: false, stepError: e.message);
        return false;
      } catch (e) {
        state = state.copyWith(
          isAdvancing: false,
          stepError: 'Haushalt konnte nicht eingerichtet werden: $e',
        );
        return false;
      }
      state = state.copyWith(isAdvancing: false);
    }
    chooseHouseholdJoin(choice);
    return true;
  }

  /// POL-57 Phase 5 — marks the Budget screen as visited, including an
  /// explicit skip. Purely local UI-navigation bookkeeping — see
  /// [OnboardingDraft.budgetStepAnswered]'s doc comment for why this exists
  /// alongside [setMonthlyBudget] rather than being derived from it.
  void markBudgetStepAnswered() {
    state = state.copyWith(
      draft: state.draft.copyWith(budgetStepAnswered: true),
    );
    _persistCache();
  }

  // --- POL-57 Phase 5: Food Mode + Safety (dietary profile + restrictions) --

  /// The Safety screen's hard-exclusions list. Local-only until
  /// [commitDietaryProfileIfNeeded] persists it alongside
  /// [OnboardingDraft.dietaryPreference] — an empty list here is a real,
  /// valid "Keine" answer once explicitly confirmed via that method, never
  /// a silently-assumed default (see [OnboardingDraft.restrictions]'s doc
  /// comment).
  void setRestrictions(List<String> restrictions) {
    state = state.copyWith(
      draft: state.draft.copyWith(restrictions: restrictions),
    );
    _persistCache();
  }

  /// Persists Food Mode + Safety together via the single canonical
  /// `PUT /users/me/dietary-profile` write, once a preference is actually
  /// chosen. Safe to call more than once — the endpoint is a full-replace
  /// PUT, so a repeat call with the same values is idempotent; this is
  /// exactly why the Safety screen can call this on every "Weiter" tap
  /// without tracking whether the previous call already succeeded.
  ///
  /// Returns `false` (with `stepError` set, or simply `false` if no
  /// preference has been chosen at all) when the caller must not advance.
  Future<bool> commitDietaryProfileIfNeeded() async {
    final preference = state.draft.dietaryPreference;
    if (preference == null) return false;
    state = state.copyWith(isAdvancing: true, clearStepError: true);
    try {
      await ref
          .read(onboardingPrerequisitesRepositoryProvider)
          .saveDietaryProfile(
            preference,
            restrictions: state.draft.restrictions,
          );
      state = state.copyWith(
        isAdvancing: false,
        draft: state.draft.copyWith(dietaryProfileCommitted: true),
      );
      _persistCache();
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
  }

  /// Step 1 of the invite-code sub-flow: resolves [token] to safe preview
  /// data WITHOUT joining anything yet — mirrors
  /// `HouseholdRepository.previewInvitation`'s own "preview before accept"
  /// contract exactly.
  Future<void> previewInvitation(String token) async {
    state = state.copyWith(
      invitation: HouseholdInvitationState(
        status: HouseholdInvitationStatus.previewing,
        token: token,
      ),
    );
    try {
      final preview = await ref
          .read(householdRepositoryProvider)
          .previewInvitation(token);
      state = state.copyWith(
        invitation: HouseholdInvitationState(
          status: HouseholdInvitationStatus.previewed,
          token: token,
          preview: preview,
        ),
      );
    } on ApiException catch (e) {
      state = state.copyWith(
        invitation: HouseholdInvitationState(
          status: HouseholdInvitationStatus.error,
          token: token,
          error: e.message,
        ),
      );
    } catch (e) {
      state = state.copyWith(
        invitation: HouseholdInvitationState(
          status: HouseholdInvitationStatus.error,
          token: token,
          error: 'Einladung konnte nicht geladen werden: $e',
        ),
      );
    }
  }

  /// Step 2: the user has seen the preview and explicitly confirmed. Only
  /// callable once a preview actually succeeded — never accepts a
  /// client-supplied workspace id; the joined workspace id comes back from
  /// the backend's own accept response and is verified again via
  /// `SessionController.refreshWorkspacesAndSelect` before anything is
  /// trusted locally. On success, also sets this as the onboarding active
  /// workspace through the existing canonical
  /// `PATCH /onboarding/{ws}/active-workspace` path.
  Future<bool> acceptPreviewedInvitation() async {
    final invitation = state.invitation;
    if (!invitation.isPreviewed || invitation.token == null) return false;

    state = state.copyWith(
      invitation: invitation.copyWith(
        status: HouseholdInvitationStatus.accepting,
      ),
    );
    try {
      final result = await ref
          .read(householdRepositoryProvider)
          .acceptInvitation(invitation.token!);
      await ref
          .read(sessionControllerProvider.notifier)
          .refreshWorkspacesAndSelect(result.workspaceId);
      await ref
          .read(onboardingRepositoryProvider)
          .setActiveWorkspace(result.workspaceId);

      analytics.capture(const WorkspaceJoined());

      state = state.copyWith(
        draft: state.draft.copyWith(
          householdJoinChoice: HouseholdJoinChoice.joinExisting,
        ),
        invitation: invitation.copyWith(
          status: HouseholdInvitationStatus.accepted,
          joinedWorkspaceId: result.workspaceId,
        ),
      );
      _persistCache();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        invitation: invitation.copyWith(
          status: HouseholdInvitationStatus.error,
          error: e.message,
        ),
      );
      return false;
    } catch (e) {
      // Covers the deliberate `StateError` `refreshWorkspacesAndSelect`
      // throws if the newly joined workspace doesn't show up in
      // `/workspaces/mine` yet — a genuine, recoverable inconsistency, not
      // silently swallowed and not presented as "still just loading".
      state = state.copyWith(
        invitation: invitation.copyWith(
          status: HouseholdInvitationStatus.error,
          error: 'Beitritt fehlgeschlagen: $e',
        ),
      );
      return false;
    }
  }

  // --- POL-57: Inventory Genesis ----------------------------------------------
  //
  // Purely local bookkeeping — no backend capability exists to persist
  // "genesis completed/skipped" itself; real inventory capture (kitchen
  // audit / quick add) already writes through its own existing endpoints.
  // This only remembers WHICH of those two paths the user took, so
  // [firstProofEligibility] can truthfully know whether the proof step may
  // ever imply inventory awareness.

  void setInventoryGenesisStatus(InventoryGenesisStatus status) {
    state = state.copyWith(
      draft: state.draft.copyWith(inventoryGenesisStatus: status),
    );
    _persistCache();
  }

  // --- POL-57: First Personalized Proof eligibility ---------------------------

  /// Minimal derived facts for the (not-yet-built) proof screen — see
  /// [FirstProofEligibility]'s doc comment. No ranking, no synthesized
  /// data: purely a readout of already-known local/session state.
  FirstProofEligibility get firstProofEligibility => FirstProofEligibility(
    primaryGoal: state.draft.primaryGoal,
    hasInventoryKnowledge:
        state.draft.inventoryGenesisStatus == InventoryGenesisStatus.completed,
    activeWorkspaceId: _workspaceId,
  );

  // --- Step: Sync (invite) ----------------------------------------------------
  //
  // SPEC-011F: no invite/redemption domain exists end to end (see
  // OnboardingRepository's class doc comment) — there is no method here to
  // call, and no onboarding UI offers an action that would need one.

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
        final committed = await commitBudgetIfNeeded();
        state = state.copyWith(isAdvancing: false);
        return committed;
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
                calculationSex: state.draft.calculationSex!,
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
              .saveDietaryProfile(
                state.draft.dietaryPreference!,
                restrictions: state.draft.restrictions,
              );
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
      final event = RecoverableErrorEvent.forFlow(
        RecoverableErrorFlow.onboarding,
        e,
      );
      if (event != null) analytics.capture(event);
      final missing = e.detail?['missing_steps'];
      final needsInventory =
          missing is List && missing.contains('inventory_item');
      state = state.copyWith(
        isSubmitting: false,
        submitError:
            needsInventory
                ? 'Für den Start fehlt noch mindestens ein Artikel in deinem Vorrat.'
                : e.message,
        submitNeedsInventory: needsInventory,
      );
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        submitError:
            'Die Einrichtung konnte nicht abgeschlossen werden. Bitte versuche es erneut.',
      );
    }
  }
}

final onboardingFlowProvider =
    AutoDisposeNotifierProvider<OnboardingFlowController, OnboardingFlowState>(
      OnboardingFlowController.new,
    );

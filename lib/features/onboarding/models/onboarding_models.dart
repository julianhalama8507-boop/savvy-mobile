/// Dart models for the mandatory onboarding funnel.
///
/// SPEC-011C: this file previously assumed one giant, backend-ignored
/// completion payload (`OnboardingDraft.toJson()` sent whole to
/// `POST /onboarding/{workspace_id}/complete`). The real backend contract
/// (verified against `savvy/domain/onboarding/router.py`,
/// `savvy/domain/profile/*`, `savvy/domain/nutrition/*`) instead requires
/// each canonical record to be persisted through its own dedicated
/// endpoint *before* completion is called:
///
///  * `PUT  /users/me/body-profile`
///  * `PUT  /users/me/dietary-profile`
///  * `POST /users/me/nutrition-baseline/calculate` (preview only)
///  * `POST /users/me/nutrition-baseline/confirm`   (persists)
///  * `PATCH /finance/{workspace_id}/budget`
///  * `POST /onboarding/{workspace_id}/complete`    (no body — just checks)
///
/// `OnboardingDraft` remains the single mutable in-progress answer set for
/// the wizard UI and the local resume cache, but `toJson`/`fromJson` here
/// are now purely the *local cache* wire format — nothing in this file is
/// sent to the backend as one blob any more.
///
/// SPEC-011C correction pass (CTO review):
///  * [DietaryPreference] and [GoalType] on [OnboardingDraft] are now
///    nullable with NO default — an explicit user preference must never be
///    silently invented (see [OnboardingDraft.dietaryPreferenceValid] /
///    [OnboardingDraft.goalInputValid]).
///  * [OnboardingDraft.copyWith] gained explicit `clearXxx` flags for every
///    nullable field that must support "explicitly set to null" as a
///    distinct operation from "leave unchanged" — a plain optional
///    parameter cannot express that distinction in Dart, and this mirrors
///    the `clearSubmitError`-style convention already used elsewhere in
///    this codebase rather than introducing a new abstraction.
///  * Per-step advance validity (`step1Valid`/`bodyProfileValid`/
///    `dietaryPreferenceValid`/`baselineIsConfirmed`) now lives only here,
///    on the model — both the controller's navigation guard and the
///    button-enablement logic in the UI read the same getters, so the two
///    can never drift out of sync with each other (see
///    `OnboardingFlowState.canAdvance` in `onboarding_flow_controller.dart`).
library;

import '../../household/models/household_models.dart' show InvitationPreview;

/// Step: household composition. Drives budget-per-head framing later on.
///
/// Unlike [DietaryPreference]/[GoalType], `single` remains a genuine
/// default here rather than an invented one: the backend itself treats
/// `single` as a valid, complete household state requiring no further
/// action (see `savvy/domain/onboarding/router.py::complete_onboarding`'s
/// docstring — "there is no equivalent household check ... single ... is
/// itself a valid, complete state"), so defaulting to it does not invent
/// a preference the user never expressed.
enum HouseholdModel {
  single('single', 'Single', 'Nur ich'),
  pair('pair', 'Paar', 'Wir zu zweit'),
  wg('wg', 'WG', 'Wohngemeinschaft');

  const HouseholdModel(this.apiValue, this.label, this.subtitle);

  final String apiValue;
  final String label;
  final String subtitle;

  static HouseholdModel fromApi(String? value) =>
      HouseholdModel.values.firstWhere(
        (m) => m.apiValue == value,
        orElse: () => HouseholdModel.single,
      );
}

/// Dietary preference. Mirrors `savvy.domain.profile.models.DietaryPreference`
/// exactly (`none` / `vegetarian` / `vegan`) — the real backend enum, not a
/// guess.
enum DietaryPreference {
  none('none', 'Alles', 'Keine Einschränkung'),
  vegetarian('vegetarian', 'Vegetarisch', 'Kein Fleisch, kein Fisch'),
  vegan('vegan', 'Vegan', 'Rein pflanzlich');

  const DietaryPreference(this.apiValue, this.label, this.subtitle);

  final String apiValue;
  final String label;
  final String subtitle;

  /// Returns `null` for anything that isn't a real, known value —
  /// deliberately does NOT default to [none]. `none` ("Alles") is itself a
  /// meaningful, selectable preference, not a safe fallback for "nothing
  /// chosen yet"; conflating the two would silently invent a preference
  /// the user never picked (CTO finding 3).
  static DietaryPreference? fromApi(String? value) {
    for (final preference in DietaryPreference.values) {
      if (preference.apiValue == value) return preference;
    }
    return null;
  }
}

/// Activity level. Mirrors `savvy.domain.nutrition.calculator.ActivityLevel`
/// exactly — used both for the body-profile write and the baseline
/// calculation, which reads it back off the already-saved profile.
enum ActivityLevel {
  sedentary('sedentary', 'Sitzend', 'Bürojob, kaum Bewegung'),
  light('light', 'Leicht aktiv', '1–2× Sport pro Woche'),
  moderate('moderate', 'Mäßig aktiv', '3–5× Sport pro Woche'),
  active('active', 'Aktiv', '6–7× Sport pro Woche'),
  veryActive(
    'very_active',
    'Sehr aktiv',
    'Tägliches intensives Training oder körperliche Arbeit',
  );

  const ActivityLevel(this.apiValue, this.label, this.subtitle);

  final String apiValue;
  final String label;
  final String subtitle;

  static ActivityLevel? fromApi(String? value) {
    for (final level in ActivityLevel.values) {
      if (level.apiValue == value) return level;
    }
    return null;
  }
}

/// Calculator-only physiological input for the Mifflin-St Jeor formula.
/// Mirrors `savvy.domain.nutrition.calculator.CalculationSex` exactly.
///
/// NOT a gender-identity field and NOT [CharacterVariant] — the two are
/// structurally unrelated and must never be conflated. UI copy for this
/// field is always framed as "für die Kalorienberechnung", never as a
/// general profile/identity question.
enum CalculationSex {
  male('male', 'Männlich'),
  female('female', 'Weiblich');

  const CalculationSex(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static CalculationSex? fromApi(String? value) {
    for (final sex in CalculationSex.values) {
      if (sex.apiValue == value) return sex;
    }
    return null;
  }
}

/// Nutrition goal. Mirrors `savvy.domain.nutrition.calculator.GoalType`
/// exactly. `weightChange` is the only variant that requires
/// [OnboardingDraft.weightChangeRateKgPerWeek].
///
/// No value here is a safe "default" — a nutrition goal is exactly the
/// kind of explicit user intent the backend must never receive without the
/// user having actually chosen it (CTO finding 3), so this enum carries no
/// implicit fallback the way [DietaryPreference.fromApi] used to.
enum GoalType {
  health('health', 'Gesünder essen', 'Erhaltung, bewusstere Ernährung'),
  muscleGain('muscle_gain', 'Muskeln aufbauen', 'Leichter Kalorienüberschuss'),
  weightChange(
    'weight_change',
    'Gewicht verändern',
    'Ab- oder zunehmen, mit Tempo',
  ),
  organization(
    'organization',
    'Einfach organisiert sein',
    'Erhaltung, weniger Entscheidungen treffen',
  );

  const GoalType(this.apiValue, this.label, this.subtitle);

  final String apiValue;
  final String label;
  final String subtitle;

  static GoalType? fromApi(String? value) {
    for (final goal in GoalType.values) {
      if (goal.apiValue == value) return goal;
    }
    return null;
  }
}

/// POL-57 / Premium Onboarding V2 — character PRESENTATION only, not a
/// gender-identity field. No accessories, no personal-identity inference.
/// Mirrors `savvy.domain.profile.models.CharacterVariant` exactly.
enum CharacterVariant {
  neutral('neutral'),
  poldi('poldi'),
  polina('polina'),
  diverse('diverse');

  const CharacterVariant(this.apiValue);

  final String apiValue;

  static CharacterVariant? fromApi(String? value) {
    for (final variant in CharacterVariant.values) {
      if (variant.apiValue == value) return variant;
    }
    return null;
  }
}

/// POL-57 — the user's primary product goal, chosen once during onboarding.
/// Deliberately a separate, distinct concept from [GoalType] (a
/// nutrition-calculation input) — this is a coarse product-experience
/// preference and must never be conflated with or substituted for it.
/// Mirrors `savvy.domain.profile.models.PrimaryGoal` exactly.
enum PrimaryGoal {
  reduceMentalLoad('reduce_mental_load'),
  eatBetter('eat_better'),
  shopSmarter('shop_smarter'),
  reduceWaste('reduce_waste');

  const PrimaryGoal(this.apiValue);

  final String apiValue;

  static PrimaryGoal? fromApi(String? value) {
    for (final goal in PrimaryGoal.values) {
      if (goal.apiValue == value) return goal;
    }
    return null;
  }
}

/// Mirrors `ExperienceProfileOut` — `GET`/`PATCH /users/me/experience-profile`
/// (POL-57). Every field stays nullable until explicitly chosen; no
/// client-side default ever invents a choice the user never made.
class UserExperienceProfile {
  const UserExperienceProfile({
    this.characterVariant,
    this.primaryGoal,
    this.nutritionPersonalizationEnabled,
    required this.updatedAt,
  });

  final CharacterVariant? characterVariant;
  final PrimaryGoal? primaryGoal;
  final bool? nutritionPersonalizationEnabled;

  /// Raw ISO-8601 string, never reformatted — matches the
  /// `BodyProfile.updatedAt`/`DietaryProfile.updatedAt` convention.
  final String updatedAt;

  factory UserExperienceProfile.fromJson(Map<String, dynamic> json) =>
      UserExperienceProfile(
        characterVariant: CharacterVariant.fromApi(
          json['character_variant'] as String?,
        ),
        primaryGoal: PrimaryGoal.fromApi(json['primary_goal'] as String?),
        nutritionPersonalizationEnabled:
            json['nutrition_personalization_enabled'] as bool?,
        updatedAt: json['updated_at'] as String,
      );
}

/// POL-57 — the onboarding "Household Reality" screen's three choices.
/// Purely local orchestration state: the backend has no matching field, it
/// only ever sees the resulting actions this choice drives (a `setMode`
/// call, or the invitation accept flow) — see
/// `OnboardingFlowController`'s household-join methods.
enum HouseholdJoinChoice { solo, createShared, joinExisting }

/// POL-57 — whether Inventory Genesis was completed or explicitly skipped.
/// Purely local: no backend endpoint exists for this signal. Read by
/// [FirstProofEligibility] so a later proof step can truthfully know
/// whether it may claim inventory awareness.
enum InventoryGenesisStatus { completed, skipped }

/// POL-57 — transient state for the "I have an invite code" onboarding
/// sub-flow. Deliberately NOT part of [OnboardingDraft] / the local resume
/// cache: a raw invite token and its preview are ephemeral, per-attempt
/// data — a relaunch should never resurrect a possibly-stale/expired one.
enum HouseholdInvitationStatus {
  idle,
  previewing,
  previewed,
  accepting,
  accepted,
  error,
}

class HouseholdInvitationState {
  const HouseholdInvitationState({
    this.status = HouseholdInvitationStatus.idle,
    this.token,
    this.preview,
    this.joinedWorkspaceId,
    this.error,
  });

  final HouseholdInvitationStatus status;
  final String? token;
  final InvitationPreview? preview;
  final String? joinedWorkspaceId;
  final String? error;

  bool get isPreviewed =>
      status == HouseholdInvitationStatus.previewed && preview != null;
  bool get isAccepted => status == HouseholdInvitationStatus.accepted;

  HouseholdInvitationState copyWith({
    HouseholdInvitationStatus? status,
    String? token,
    InvitationPreview? preview,
    bool clearPreview = false,
    String? joinedWorkspaceId,
    String? error,
    bool clearError = false,
  }) {
    return HouseholdInvitationState(
      status: status ?? this.status,
      token: token ?? this.token,
      preview: clearPreview ? null : (preview ?? this.preview),
      joinedWorkspaceId: joinedWorkspaceId ?? this.joinedWorkspaceId,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// POL-57 — minimal typed eligibility facts for the (not-yet-built) First
/// Personalized Proof screen. Pure derived data: no recommendation ranking,
/// no synthesized facts — Flutter must never invent what the proof shows,
/// only decide (in a later phase) which truthful backend surface to
/// request based on these facts.
class FirstProofEligibility {
  const FirstProofEligibility({
    required this.primaryGoal,
    required this.hasInventoryKnowledge,
    required this.activeWorkspaceId,
  });

  final PrimaryGoal? primaryGoal;

  /// True only when Inventory Genesis was actually completed — a skip must
  /// never let the proof step imply knowledge of inventory contents.
  final bool hasInventoryKnowledge;

  final String activeWorkspaceId;

  /// Whether there is enough canonical context to even ask the backend for
  /// a personalized proof. Requesting/rendering the actual proof is a later
  /// phase's job; this only says whether that request is meaningful yet.
  bool get canRequestProof => primaryGoal != null;
}

/// Client-side validation bounds only — mirrored from
/// `savvy.domain.nutrition.calculator` (`MIN_AGE`/`MAX_AGE`/etc). The
/// backend remains authoritative; these exist purely so the UI can disable
/// "Weiter" and show a hint before a round trip, per SPEC-011C's
/// `body_profile_requirements` ("validate input locally for UX").
abstract final class BodyProfileBounds {
  static const int minAge = 15;
  static const int maxAge = 100;
  static const double minHeightCm = 100;
  static const double maxHeightCm = 250;
  static const double minWeightKg = 30;
  static const double maxWeightKg = 300;
  static const double minWeightChangeRateKgPerWeek = -0.5;
  static const double maxWeightChangeRateKgPerWeek = 0.5;
}

/// Step: one of the curated "Kühlschrank-Basics" the user can seed their
/// inventory with in a single tap.
///
/// SPEC-011C correction (CTO finding 6): picking these items is a local
/// selection only — the Inventory HTTP router is not registered on the
/// current backend (out of scope for this SPEC), so nothing here is ever
/// actually written to the fridge. Any summary of these picks must phrase this
/// accordingly ("vorgemerkt", not "vorbereitet"/"hinzugefügt").
class KickstartItem {
  const KickstartItem({
    required this.key,
    required this.label,
    required this.emoji,
  });

  final String key;
  final String label;
  final String emoji;

  /// Curated defaults. Kept client-side and static — this is a fixed set of
  /// pantry staples, not workspace data, so it doesn't need a round trip.
  static const List<KickstartItem> basics = [
    KickstartItem(key: 'milk', label: 'Milch', emoji: '🥛'),
    KickstartItem(key: 'eggs', label: 'Eier', emoji: '🥚'),
    KickstartItem(key: 'butter', label: 'Butter', emoji: '🧈'),
    KickstartItem(key: 'bread', label: 'Brot', emoji: '🍞'),
    KickstartItem(key: 'cheese', label: 'Käse', emoji: '🧀'),
  ];
}

/// Mirrors `OnboardingStatusOut`.
class OnboardingStatus {
  const OnboardingStatus({required this.hasCompletedOnboarding});

  final bool hasCompletedOnboarding;

  factory OnboardingStatus.fromJson(Map<String, dynamic> json) =>
      OnboardingStatus(
        hasCompletedOnboarding:
            json['has_completed_onboarding'] as bool? ?? false,
      );
}

/// Mirrors `NutritionBaselinePreviewOut` — a preview from
/// `POST /users/me/nutrition-baseline/calculate`. Never persisted by the
/// backend on its own; only shown to the user for review before an
/// explicit confirm.
class NutritionBaselinePreview {
  const NutritionBaselinePreview({
    required this.dailyCalories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.bmr,
    required this.tdee,
    required this.clampedToMinimum,
    required this.sexAssumptionNote,
    required this.bodyProfileUpdatedAt,
  });

  final int dailyCalories;
  final int proteinG;
  final int carbsG;
  final int fatG;
  final double bmr;
  final double tdee;
  final bool clampedToMinimum;
  final String sexAssumptionNote;

  /// SPEC-015A: the exact `UserBodyProfile.updated_at` this preview was
  /// calculated from — echoed back verbatim on confirm so the backend can
  /// detect a body-profile edit that happened between preview and confirm.
  /// Carried as the raw ISO-8601 string the backend returned; never
  /// reformatted, so it round-trips byte-for-byte.
  final String bodyProfileUpdatedAt;

  factory NutritionBaselinePreview.fromJson(Map<String, dynamic> json) =>
      NutritionBaselinePreview(
        dailyCalories: (json['daily_calories'] as num).toInt(),
        proteinG: (json['protein_g'] as num).toInt(),
        carbsG: (json['carbs_g'] as num).toInt(),
        fatG: (json['fat_g'] as num).toInt(),
        bmr: (json['bmr'] as num).toDouble(),
        tdee: (json['tdee'] as num).toDouble(),
        clampedToMinimum: json['clamped_to_minimum'] as bool? ?? false,
        sexAssumptionNote: json['sex_assumption_note'] as String? ?? '',
        bodyProfileUpdatedAt: json['body_profile_updated_at'] as String,
      );
}

/// The figures the user actually confirmed, echoed back by
/// `POST /users/me/nutrition-baseline/confirm`. Kept separate from
/// [NutritionBaselinePreview] so the UI can always tell "shown" apart from
/// "persisted" — the ready-step summary must only ever display a confirmed
/// value, never an unconfirmed preview.
class ConfirmedBaseline {
  const ConfirmedBaseline({
    required this.dailyCalories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
  });

  final int dailyCalories;
  final int proteinG;
  final int carbsG;
  final int fatG;

  factory ConfirmedBaseline.fromPreview(NutritionBaselinePreview preview) =>
      ConfirmedBaseline(
        dailyCalories: preview.dailyCalories,
        proteinG: preview.proteinG,
        carbsG: preview.carbsG,
        fatG: preview.fatG,
      );
}

/// The accumulated, mutable answers collected across the onboarding steps.
/// Immutable value snapshots — every setter on the controller produces a
/// new [OnboardingDraft] via [copyWith].
class OnboardingDraft {
  const OnboardingDraft({
    this.householdName = '',
    this.householdModel = HouseholdModel.single,
    this.monthlyBudget,
    this.dietaryPreference,
    this.restrictions = const <String>[],
    this.age,
    this.heightCm,
    this.weightKg,
    this.activityLevel,
    this.calculationSex,
    this.goalType,
    this.weightChangeRateKgPerWeek,
    this.calorieAdjustmentKcal = 0,
    this.baselinePreview,
    this.confirmedBaseline,
    this.characterVariant,
    this.primaryGoal,
    this.nutritionPersonalizationEnabled,
    this.householdJoinChoice,
    this.inventoryGenesisStatus,
    this.inviteGenerated = false,
    this.inviteUrl,
    this.kickstartKeys = const <String>{},
    this.budgetStepAnswered = false,
    this.dietaryProfileCommitted = false,
  });

  final String householdName;
  final HouseholdModel householdModel;

  /// POL-57: no default (was a fake, hardcoded `400`) — `null` means
  /// "not yet decided". A skipped budget stays `null` in this draft;
  /// `Workspace.monthly_budget == 0` on the backend is a SEPARATE fact
  /// ("not configured") that this field must never be conflated with —
  /// see `OnboardingFlowController`'s budget-commit logic.
  final double? monthlyBudget;

  /// No default (CTO finding 3) — `null` means "not yet chosen". `none`
  /// ("Alles") is a real, selectable value, not a fallback for "unset".
  final DietaryPreference? dietaryPreference;

  /// POL-57: the canonical hard-exclusions list (allergies/intolerances).
  /// An empty list may legitimately mean "none" — this is never magic-value
  /// encoded, and is sent to the same `PUT /users/me/dietary-profile`
  /// endpoint `dietaryPreference` already uses (no second allergies store).
  final List<String> restrictions;

  // Body profile — PUT /users/me/body-profile.
  final int? age;
  final double? heightCm;
  final double? weightKg;
  final ActivityLevel? activityLevel;

  /// POL-57 pre-beta pass — calculator-only physiological input (see
  /// [CalculationSex]'s doc comment). Required by the backend on every new
  /// `PUT /users/me/body-profile` write, exactly like the other three body-
  /// profile fields above — never derived from [characterVariant].
  final CalculationSex? calculationSex;

  // Nutrition baseline — POST .../calculate then .../confirm.
  /// No default (CTO finding 3) — `null` means "not yet chosen".
  final GoalType? goalType;
  final double? weightChangeRateKgPerWeek;
  final NutritionBaselinePreview? baselinePreview;
  final ConfirmedBaseline? confirmedBaseline;

  /// POL-57 pre-beta pass — local-only UI state for "Dein Kalorienziel"'s
  /// -50/+50 controls. A signed offset from [baselinePreview]'s own
  /// `dailyCalories`, sent to `.../confirm` as `calorie_adjustment` — the
  /// backend, never this app, recalculates the adjusted target's macros
  /// (see [OnboardingFlowController.confirmBaseline]). Reset to 0 whenever
  /// a fresh preview is calculated, so a stale adjustment from a previous
  /// goal/rate never silently carries over.
  final int calorieAdjustmentKcal;

  // POL-57 — Premium Onboarding V2 experience-profile fields. Canonically
  // persisted via `PATCH /users/me/experience-profile`
  // (`OnboardingFlowController.setCharacterVariant`/`setPrimaryGoal`/
  // `setNutritionPersonalizationEnabled`). Deliberately EXCLUDED from
  // `toJson`/`fromJson` below — see that method's doc comment for why the
  // local resume cache must never be the source of truth for these three.
  final CharacterVariant? characterVariant;
  final PrimaryGoal? primaryGoal;

  /// Tri-state by design: `null` (not asked yet) / `false` (declined) /
  /// `true` (enabled) are three genuinely different facts — completion
  /// logic and the conditional nutrition flow both depend on telling
  /// "declined" apart from "not asked yet".
  final bool? nutritionPersonalizationEnabled;

  /// POL-57 — local-only orchestration flag for the Household Reality
  /// screen; see [HouseholdJoinChoice]'s doc comment.
  final HouseholdJoinChoice? householdJoinChoice;

  /// POL-57 — local-only; see [InventoryGenesisStatus]'s doc comment.
  final InventoryGenesisStatus? inventoryGenesisStatus;

  final bool inviteGenerated;
  final String? inviteUrl;
  final Set<String> kickstartKeys;

  /// POL-57 Phase 5 — local-only UI-navigation bookkeeping, same category
  /// as [inviteGenerated]/[kickstartKeys] above: the Budget screen's answer
  /// (including an explicit skip) is genuinely optional and
  /// [monthlyBudget] staying `null` is indistinguishable between "declined"
  /// and "not shown yet" on its own — this flag disambiguates the two so a
  /// relaunch mid-flow does not skip the screen for a user who never saw
  /// it, without inventing any backend field for it (Budget has no
  /// backend-side "answered" concept and does not need one — see
  /// [OnboardingFlowController.commitBudgetIfNeeded]).
  final bool budgetStepAnswered;

  /// POL-57 Phase 5 — same rationale as [budgetStepAnswered], for the
  /// combined Food Mode + Safety screens: [dietaryPreference] becomes
  /// non-null as soon as Food Mode is chosen, but [restrictions] staying
  /// empty is ambiguous between "explicitly none" and "Safety not reached
  /// yet". True only once the combined `PUT /users/me/dietary-profile`
  /// write in [OnboardingFlowController.commitDietaryProfileIfNeeded] has
  /// actually succeeded.
  final bool dietaryProfileCommitted;

  /// Step 1 is complete once the household has a name — `householdModel`
  /// already has a sane, deliberate default (single); `monthlyBudget` is
  /// answered on its own later step and is never required here.
  bool get step1Valid => householdName.trim().isNotEmpty;

  /// Body-profile step is complete once every backend-required field is
  /// present and within the same bounds the backend itself enforces.
  bool get bodyProfileValid =>
      age != null &&
      age! >= BodyProfileBounds.minAge &&
      age! <= BodyProfileBounds.maxAge &&
      heightCm != null &&
      heightCm! >= BodyProfileBounds.minHeightCm &&
      heightCm! <= BodyProfileBounds.maxHeightCm &&
      weightKg != null &&
      weightKg! >= BodyProfileBounds.minWeightKg &&
      weightKg! <= BodyProfileBounds.maxWeightKg &&
      activityLevel != null &&
      calculationSex != null;

  /// CTO finding 3 — the dietary step cannot be left without an explicit
  /// choice; `null` (nothing tapped yet) is never treated as "Alles".
  bool get dietaryPreferenceValid => dietaryPreference != null;

  /// Only `weightChange` needs a rate — mirrors the backend's
  /// `NutritionBaselineConfirmRequest` model validator exactly. `null`
  /// goalType is never treated as needing (or not needing) a rate; see
  /// [goalInputValid], which requires a real selection first.
  bool get goalNeedsRate => goalType == GoalType.weightChange;

  /// CTO finding 3 — calculation cannot proceed without an explicit goal
  /// choice; `null` is never treated as [GoalType.health].
  bool get goalInputValid =>
      goalType != null && (!goalNeedsRate || weightChangeRateKgPerWeek != null);

  bool get baselineIsConfirmed => confirmedBaseline != null;

  OnboardingDraft copyWith({
    String? householdName,
    HouseholdModel? householdModel,
    double? monthlyBudget,
    bool clearMonthlyBudget = false,
    DietaryPreference? dietaryPreference,
    bool clearDietaryPreference = false,
    List<String>? restrictions,
    int? age,
    bool clearAge = false,
    double? heightCm,
    bool clearHeightCm = false,
    double? weightKg,
    bool clearWeightKg = false,
    ActivityLevel? activityLevel,
    bool clearActivityLevel = false,
    CalculationSex? calculationSex,
    bool clearCalculationSex = false,
    GoalType? goalType,
    bool clearGoalType = false,
    double? weightChangeRateKgPerWeek,
    bool clearWeightChangeRate = false,
    int? calorieAdjustmentKcal,
    NutritionBaselinePreview? baselinePreview,
    bool clearBaselinePreview = false,
    ConfirmedBaseline? confirmedBaseline,
    bool clearConfirmedBaseline = false,
    CharacterVariant? characterVariant,
    bool clearCharacterVariant = false,
    PrimaryGoal? primaryGoal,
    bool clearPrimaryGoal = false,
    bool? nutritionPersonalizationEnabled,
    bool clearNutritionPersonalizationEnabled = false,
    HouseholdJoinChoice? householdJoinChoice,
    InventoryGenesisStatus? inventoryGenesisStatus,
    bool? inviteGenerated,
    String? inviteUrl,
    Set<String>? kickstartKeys,
    bool? budgetStepAnswered,
    bool? dietaryProfileCommitted,
  }) {
    return OnboardingDraft(
      householdName: householdName ?? this.householdName,
      householdModel: householdModel ?? this.householdModel,
      monthlyBudget:
          clearMonthlyBudget ? null : (monthlyBudget ?? this.monthlyBudget),
      dietaryPreference:
          clearDietaryPreference
              ? null
              : (dietaryPreference ?? this.dietaryPreference),
      restrictions: restrictions ?? this.restrictions,
      age: clearAge ? null : (age ?? this.age),
      heightCm: clearHeightCm ? null : (heightCm ?? this.heightCm),
      weightKg: clearWeightKg ? null : (weightKg ?? this.weightKg),
      activityLevel:
          clearActivityLevel ? null : (activityLevel ?? this.activityLevel),
      calculationSex:
          clearCalculationSex ? null : (calculationSex ?? this.calculationSex),
      goalType: clearGoalType ? null : (goalType ?? this.goalType),
      weightChangeRateKgPerWeek:
          clearWeightChangeRate
              ? null
              : (weightChangeRateKgPerWeek ?? this.weightChangeRateKgPerWeek),
      calorieAdjustmentKcal:
          calorieAdjustmentKcal ?? this.calorieAdjustmentKcal,
      baselinePreview:
          clearBaselinePreview
              ? null
              : (baselinePreview ?? this.baselinePreview),
      confirmedBaseline:
          clearConfirmedBaseline
              ? null
              : (confirmedBaseline ?? this.confirmedBaseline),
      characterVariant:
          clearCharacterVariant
              ? null
              : (characterVariant ?? this.characterVariant),
      primaryGoal: clearPrimaryGoal ? null : (primaryGoal ?? this.primaryGoal),
      nutritionPersonalizationEnabled:
          clearNutritionPersonalizationEnabled
              ? null
              : (nutritionPersonalizationEnabled ??
                  this.nutritionPersonalizationEnabled),
      householdJoinChoice: householdJoinChoice ?? this.householdJoinChoice,
      inventoryGenesisStatus:
          inventoryGenesisStatus ?? this.inventoryGenesisStatus,
      inviteGenerated: inviteGenerated ?? this.inviteGenerated,
      inviteUrl: inviteUrl ?? this.inviteUrl,
      kickstartKeys: kickstartKeys ?? this.kickstartKeys,
      budgetStepAnswered: budgetStepAnswered ?? this.budgetStepAnswered,
      dietaryProfileCommitted:
          dietaryProfileCommitted ?? this.dietaryProfileCommitted,
    );
  }

  /// Local resume-cache wire format only (see [OnboardingLocalCache]) — no
  /// longer sent to the backend as a completion payload. Deliberately
  /// excludes [baselinePreview]/[confirmedBaseline] for the reason already
  /// documented above, and — POL-57 — ALSO excludes [characterVariant]/
  /// [primaryGoal]/[nutritionPersonalizationEnabled]: those three are
  /// canonically owned by `GET /users/me/experience-profile`, and this
  /// cache must never let a stale local copy override (or, on another
  /// device, silently substitute for) the server's own truth. A relaunch
  /// always re-syncs them from the backend
  /// (`OnboardingFlowController.syncExperienceProfileFromServer`) rather
  /// than trusting whatever this cache last saw.
  Map<String, dynamic> toJson() => {
    'household_name': householdName.trim(),
    'household_model': householdModel.apiValue,
    'monthly_budget': monthlyBudget,
    'dietary_preference': dietaryPreference?.apiValue,
    'restrictions': restrictions,
    'age': age,
    'height_cm': heightCm,
    'weight_kg': weightKg,
    'activity_level': activityLevel?.apiValue,
    'calculation_sex': calculationSex?.apiValue,
    'goal_type': goalType?.apiValue,
    'weight_change_rate_kg_per_week': weightChangeRateKgPerWeek,
    'household_join_choice': householdJoinChoice?.name,
    'inventory_genesis_status': inventoryGenesisStatus?.name,
    'invite_generated': inviteGenerated,
    'kickstart_item_keys': kickstartKeys.toList(),
    'budget_step_answered': budgetStepAnswered,
    'dietary_profile_committed': dietaryProfileCommitted,
  };

  factory OnboardingDraft.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['kickstart_item_keys'];
    final rawRestrictions = json['restrictions'];
    return OnboardingDraft(
      householdName: json['household_name'] as String? ?? '',
      householdModel: HouseholdModel.fromApi(
        json['household_model'] as String?,
      ),
      // POL-57: no `?? 400` fallback any more — a cache entry with no
      // monthly_budget (or one saved before this field existed) restores as
      // genuinely null, not a fake 400.
      monthlyBudget: (json['monthly_budget'] as num?)?.toDouble(),
      dietaryPreference: DietaryPreference.fromApi(
        json['dietary_preference'] as String?,
      ),
      restrictions:
          rawRestrictions is List
              ? rawRestrictions.map((e) => e.toString()).toList()
              : const <String>[],
      age: (json['age'] as num?)?.toInt(),
      heightCm: (json['height_cm'] as num?)?.toDouble(),
      weightKg: (json['weight_kg'] as num?)?.toDouble(),
      activityLevel: ActivityLevel.fromApi(json['activity_level'] as String?),
      calculationSex: CalculationSex.fromApi(
        json['calculation_sex'] as String?,
      ),
      goalType: GoalType.fromApi(json['goal_type'] as String?),
      weightChangeRateKgPerWeek:
          (json['weight_change_rate_kg_per_week'] as num?)?.toDouble(),
      householdJoinChoice: _householdJoinChoiceFromName(
        json['household_join_choice'] as String?,
      ),
      inventoryGenesisStatus: _inventoryGenesisStatusFromName(
        json['inventory_genesis_status'] as String?,
      ),
      inviteGenerated: json['invite_generated'] as bool? ?? false,
      inviteUrl: json['invite_url'] as String?,
      kickstartKeys:
          rawKeys is List
              ? rawKeys.map((e) => e.toString()).toSet()
              : const <String>{},
      budgetStepAnswered: json['budget_step_answered'] as bool? ?? false,
      dietaryProfileCommitted:
          json['dietary_profile_committed'] as bool? ?? false,
    );
  }

  static HouseholdJoinChoice? _householdJoinChoiceFromName(String? name) {
    for (final choice in HouseholdJoinChoice.values) {
      if (choice.name == name) return choice;
    }
    return null;
  }

  static InventoryGenesisStatus? _inventoryGenesisStatusFromName(String? name) {
    for (final status in InventoryGenesisStatus.values) {
      if (status.name == name) return status;
    }
    return null;
  }
}

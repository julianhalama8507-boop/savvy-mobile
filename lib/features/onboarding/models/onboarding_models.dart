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

  static HouseholdModel fromApi(String? value) => HouseholdModel.values
      .firstWhere((m) => m.apiValue == value, orElse: () => HouseholdModel.single);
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
  veryActive('very_active', 'Sehr aktiv', 'Tägliches intensives Training oder körperliche Arbeit');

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
  weightChange('weight_change', 'Gewicht verändern', 'Ab- oder zunehmen, mit Tempo'),
  organization('organization', 'Einfach organisiert sein', 'Erhaltung, weniger Entscheidungen treffen');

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
/// actually written to the fridge. [ReadyStep] must phrase this
/// accordingly ("vorgemerkt", not "vorbereitet"/"hinzugefügt").
class KickstartItem {
  const KickstartItem({required this.key, required this.label, required this.emoji});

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

  factory OnboardingStatus.fromJson(Map<String, dynamic> json) => OnboardingStatus(
        hasCompletedOnboarding: json['has_completed_onboarding'] as bool? ?? false,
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

  factory NutritionBaselinePreview.fromJson(Map<String, dynamic> json) => NutritionBaselinePreview(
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

  factory ConfirmedBaseline.fromPreview(NutritionBaselinePreview preview) => ConfirmedBaseline(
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
    this.monthlyBudget = 400,
    this.dietaryPreference,
    this.age,
    this.heightCm,
    this.weightKg,
    this.activityLevel,
    this.goalType,
    this.weightChangeRateKgPerWeek,
    this.baselinePreview,
    this.confirmedBaseline,
    this.inviteGenerated = false,
    this.inviteUrl,
    this.kickstartKeys = const <String>{},
  });

  final String householdName;
  final HouseholdModel householdModel;
  final double monthlyBudget;

  /// No default (CTO finding 3) — `null` means "not yet chosen". `none`
  /// ("Alles") is a real, selectable value, not a fallback for "unset".
  final DietaryPreference? dietaryPreference;

  // Body profile — PUT /users/me/body-profile.
  final int? age;
  final double? heightCm;
  final double? weightKg;
  final ActivityLevel? activityLevel;

  // Nutrition baseline — POST .../calculate then .../confirm.
  /// No default (CTO finding 3) — `null` means "not yet chosen".
  final GoalType? goalType;
  final double? weightChangeRateKgPerWeek;
  final NutritionBaselinePreview? baselinePreview;
  final ConfirmedBaseline? confirmedBaseline;

  final bool inviteGenerated;
  final String? inviteUrl;
  final Set<String> kickstartKeys;

  /// Step 1 is complete once the household has a name — everything else on
  /// that step already has a sane, deliberate default (model = single,
  /// budget = 400).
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
      activityLevel != null;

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
    DietaryPreference? dietaryPreference,
    bool clearDietaryPreference = false,
    int? age,
    bool clearAge = false,
    double? heightCm,
    bool clearHeightCm = false,
    double? weightKg,
    bool clearWeightKg = false,
    ActivityLevel? activityLevel,
    bool clearActivityLevel = false,
    GoalType? goalType,
    bool clearGoalType = false,
    double? weightChangeRateKgPerWeek,
    bool clearWeightChangeRate = false,
    NutritionBaselinePreview? baselinePreview,
    bool clearBaselinePreview = false,
    ConfirmedBaseline? confirmedBaseline,
    bool clearConfirmedBaseline = false,
    bool? inviteGenerated,
    String? inviteUrl,
    Set<String>? kickstartKeys,
  }) {
    return OnboardingDraft(
      householdName: householdName ?? this.householdName,
      householdModel: householdModel ?? this.householdModel,
      monthlyBudget: monthlyBudget ?? this.monthlyBudget,
      dietaryPreference: clearDietaryPreference
          ? null
          : (dietaryPreference ?? this.dietaryPreference),
      age: clearAge ? null : (age ?? this.age),
      heightCm: clearHeightCm ? null : (heightCm ?? this.heightCm),
      weightKg: clearWeightKg ? null : (weightKg ?? this.weightKg),
      activityLevel: clearActivityLevel ? null : (activityLevel ?? this.activityLevel),
      goalType: clearGoalType ? null : (goalType ?? this.goalType),
      weightChangeRateKgPerWeek: clearWeightChangeRate
          ? null
          : (weightChangeRateKgPerWeek ?? this.weightChangeRateKgPerWeek),
      baselinePreview: clearBaselinePreview ? null : (baselinePreview ?? this.baselinePreview),
      confirmedBaseline:
          clearConfirmedBaseline ? null : (confirmedBaseline ?? this.confirmedBaseline),
      inviteGenerated: inviteGenerated ?? this.inviteGenerated,
      inviteUrl: inviteUrl ?? this.inviteUrl,
      kickstartKeys: kickstartKeys ?? this.kickstartKeys,
    );
  }

  /// Local resume-cache wire format only (see [OnboardingLocalCache]) — no
  /// longer sent to the backend as a completion payload. Deliberately
  /// excludes [baselinePreview]/[confirmedBaseline]: a relaunch mid-funnel
  /// should re-derive or re-confirm the nutrition baseline rather than
  /// silently resurrecting a possibly-stale confirmation the user never
  /// re-reviewed.
  Map<String, dynamic> toJson() => {
        'household_name': householdName.trim(),
        'household_model': householdModel.apiValue,
        'monthly_budget': monthlyBudget,
        'dietary_preference': dietaryPreference?.apiValue,
        'age': age,
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'activity_level': activityLevel?.apiValue,
        'goal_type': goalType?.apiValue,
        'weight_change_rate_kg_per_week': weightChangeRateKgPerWeek,
        'invite_generated': inviteGenerated,
        'kickstart_item_keys': kickstartKeys.toList(),
      };

  factory OnboardingDraft.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['kickstart_item_keys'];
    return OnboardingDraft(
      householdName: json['household_name'] as String? ?? '',
      householdModel: HouseholdModel.fromApi(json['household_model'] as String?),
      monthlyBudget: (json['monthly_budget'] as num?)?.toDouble() ?? 400,
      dietaryPreference: DietaryPreference.fromApi(json['dietary_preference'] as String?),
      age: (json['age'] as num?)?.toInt(),
      heightCm: (json['height_cm'] as num?)?.toDouble(),
      weightKg: (json['weight_kg'] as num?)?.toDouble(),
      activityLevel: ActivityLevel.fromApi(json['activity_level'] as String?),
      goalType: GoalType.fromApi(json['goal_type'] as String?),
      weightChangeRateKgPerWeek: (json['weight_change_rate_kg_per_week'] as num?)?.toDouble(),
      inviteGenerated: json['invite_generated'] as bool? ?? false,
      inviteUrl: json['invite_url'] as String?,
      kickstartKeys: rawKeys is List
          ? rawKeys.map((e) => e.toString()).toSet()
          : const <String>{},
    );
  }
}

/// Dart models for the "VVS-Diamant" mandatory onboarding funnel (SPEC-004).
///
/// Mirrors the assumed backend contract:
///  * `GET  /onboarding/{workspace_id}`          -> [OnboardingStatus]
///  * `POST /onboarding/{workspace_id}/complete` <- [OnboardingDraft.toJson]
///  * `POST /onboarding/{workspace_id}/invite`   -> invite link string
///
/// If the live backend uses different field names, only this file and
/// [OnboardingRepository] need to change — every widget consumes the typed
/// model, never raw JSON.
library;

/// Step 1 — household composition. Drives budget-per-head framing later on.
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

/// Step 2 — dietary preference.
enum DietaryPreference {
  none('none', 'Alles', 'Keine Einschränkung'),
  vegetarian('vegetarian', 'Vegetarisch', 'Kein Fleisch, kein Fisch'),
  vegan('vegan', 'Vegan', 'Rein pflanzlich');

  const DietaryPreference(this.apiValue, this.label, this.subtitle);

  final String apiValue;
  final String label;
  final String subtitle;

  static DietaryPreference fromApi(String? value) => DietaryPreference.values
      .firstWhere((d) => d.apiValue == value, orElse: () => DietaryPreference.none);
}

/// Step 4 — one of the curated "Kühlschrank-Basics" the user can seed their
/// inventory with in a single tap.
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

/// A standard 30/40/30 (protein/carbs/fat) macro split, mirroring
/// `MealNutrition.estimateFromKcal` in the Today domain so the calorie
/// slider previews numbers the rest of the app would also derive.
class MacroPreview {
  const MacroPreview({required this.proteinG, required this.carbsG, required this.fatG});

  final int proteinG;
  final int carbsG;
  final int fatG;

  factory MacroPreview.fromCalorieGoal(int kcal) => MacroPreview(
        proteinG: (kcal * 0.30 / 4).round(),
        carbsG: (kcal * 0.40 / 4).round(),
        fatG: (kcal * 0.30 / 9).round(),
      );
}

/// Mirrors the (assumed) `OnboardingStatusOut` schema.
class OnboardingStatus {
  const OnboardingStatus({required this.hasCompletedOnboarding});

  final bool hasCompletedOnboarding;

  factory OnboardingStatus.fromJson(Map<String, dynamic> json) => OnboardingStatus(
        hasCompletedOnboarding: json['has_completed_onboarding'] as bool? ?? false,
      );
}

/// The accumulated, mutable answers collected across the four onboarding
/// steps. Immutable value snapshots — every setter on the controller
/// produces a new [OnboardingDraft] via [copyWith].
class OnboardingDraft {
  const OnboardingDraft({
    this.householdName = '',
    this.householdModel = HouseholdModel.single,
    this.monthlyBudget = 400,
    this.dietaryPreference = DietaryPreference.none,
    this.calorieGoal = 2200,
    this.inviteGenerated = false,
    this.inviteUrl,
    this.kickstartKeys = const <String>{},
  });

  final String householdName;
  final HouseholdModel householdModel;
  final double monthlyBudget;
  final DietaryPreference dietaryPreference;
  final int calorieGoal;
  final bool inviteGenerated;
  final String? inviteUrl;
  final Set<String> kickstartKeys;

  MacroPreview get macroPreview => MacroPreview.fromCalorieGoal(calorieGoal);

  /// Step 1 is complete once the household has a name — everything else on
  /// that step already has a sane default (model = single, budget = 400).
  bool get step1Valid => householdName.trim().isNotEmpty;

  OnboardingDraft copyWith({
    String? householdName,
    HouseholdModel? householdModel,
    double? monthlyBudget,
    DietaryPreference? dietaryPreference,
    int? calorieGoal,
    bool? inviteGenerated,
    String? inviteUrl,
    Set<String>? kickstartKeys,
  }) {
    return OnboardingDraft(
      householdName: householdName ?? this.householdName,
      householdModel: householdModel ?? this.householdModel,
      monthlyBudget: monthlyBudget ?? this.monthlyBudget,
      dietaryPreference: dietaryPreference ?? this.dietaryPreference,
      calorieGoal: calorieGoal ?? this.calorieGoal,
      inviteGenerated: inviteGenerated ?? this.inviteGenerated,
      inviteUrl: inviteUrl ?? this.inviteUrl,
      kickstartKeys: kickstartKeys ?? this.kickstartKeys,
    );
  }

  Map<String, dynamic> toJson() => {
        'household_name': householdName.trim(),
        'household_model': householdModel.apiValue,
        'monthly_budget': monthlyBudget,
        'dietary_preference': dietaryPreference.apiValue,
        'calorie_goal': calorieGoal,
        'invite_generated': inviteGenerated,
        'kickstart_item_keys': kickstartKeys.toList(),
      };

  /// SPEC-011B Phase 2 — for the *local* onboarding resume cache only
  /// (`OnboardingLocalCache`). This is not the backend wire format's
  /// inverse in any authoritative sense: it just needs to round-trip
  /// whatever [toJson] produced back into a draft, tolerantly, so a
  /// malformed or stale local cache entry never crashes app start — it
  /// just falls back to field defaults.
  factory OnboardingDraft.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['kickstart_item_keys'];
    return OnboardingDraft(
      householdName: json['household_name'] as String? ?? '',
      householdModel: HouseholdModel.fromApi(json['household_model'] as String?),
      monthlyBudget: (json['monthly_budget'] as num?)?.toDouble() ?? 400,
      dietaryPreference:
          DietaryPreference.fromApi(json['dietary_preference'] as String?),
      calorieGoal: (json['calorie_goal'] as num?)?.toInt() ?? 2200,
      inviteGenerated: json['invite_generated'] as bool? ?? false,
      inviteUrl: json['invite_url'] as String?,
      kickstartKeys: rawKeys is List
          ? rawKeys.map((e) => e.toString()).toSet()
          : const <String>{},
    );
  }
}

/// Dart models for the Profile screen (SPEC-015A).
///
/// Deliberately reuses [ActivityLevel] / [DietaryPreference] / [GoalType]
/// from the onboarding feature rather than redeclaring them — they already
/// mirror the exact backend enums (`savvy.domain.nutrition.calculator`,
/// `savvy.domain.profile.models`), and a second copy would only risk
/// drifting out of sync. [NutritionBaselinePreview] is reused for the same
/// reason: Profile's recalculation preview is byte-for-byte the same shape
/// `POST /users/me/nutrition-baseline/calculate` already returns for
/// onboarding.
///
/// [NutritionBaseline] (the *confirmed*, persisted record) is new here —
/// onboarding's `ConfirmedBaseline` only ever carried the four macro
/// numbers, but Profile also needs `source`/`goalType`/timestamps to
/// render staleness and friendly source copy.
library;

import '../../onboarding/models/onboarding_models.dart'
    show ActivityLevel, CalculationSex, DietaryPreference, GoalType;

export '../../onboarding/models/onboarding_models.dart'
    show
        ActivityLevel,
        CalculationSex,
        DietaryPreference,
        GoalType,
        NutritionBaselinePreview,
        CharacterVariant,
        PrimaryGoal,
        UserExperienceProfile;

/// Mirrors `BodyProfileOut` — `GET`/`PUT /users/me/body-profile`.
class BodyProfile {
  const BodyProfile({
    required this.age,
    required this.heightCm,
    required this.weightKg,
    required this.activityLevel,
    required this.calculationSex,
    required this.updatedAt,
  });

  final int age;
  final double heightCm;
  final double weightKg;

  /// `null` only if the backend ever returns a value this client doesn't
  /// recognize — never silently mapped to a default activity level.
  final ActivityLevel? activityLevel;

  /// POL-57 pre-beta pass — calculator-only physiological input. `null`
  /// for a body profile written before this field existed (never guessed
  /// — see `savvy.domain.profile.models.UserBodyProfile.calculation_sex`'s
  /// doc comment); the Profile UI routes such a user back to this field
  /// before it lets them recalculate, exactly like a fresh onboarding user.
  final CalculationSex? calculationSex;

  /// Raw ISO-8601 string, never reformatted — this is the exact race-safety
  /// version marker `NutritionBaselinePreview.bodyProfileUpdatedAt` is
  /// compared against for staleness.
  final String updatedAt;

  factory BodyProfile.fromJson(Map<String, dynamic> json) => BodyProfile(
        age: (json['age'] as num).toInt(),
        heightCm: (json['height_cm'] as num).toDouble(),
        weightKg: (json['weight_kg'] as num).toDouble(),
        activityLevel: ActivityLevel.fromApi(json['activity_level'] as String?),
        calculationSex: CalculationSex.fromApi(
          json['calculation_sex'] as String?,
        ),
        updatedAt: json['updated_at'] as String,
      );
}

/// Mirrors `DietaryProfileOut` — `GET`/`PUT /users/me/dietary-profile`.
class DietaryProfile {
  const DietaryProfile({
    required this.dietaryPreference,
    required this.restrictions,
    required this.updatedAt,
  });

  final DietaryPreference? dietaryPreference;
  final List<String> restrictions;
  final String updatedAt;

  factory DietaryProfile.fromJson(Map<String, dynamic> json) => DietaryProfile(
        dietaryPreference: DietaryPreference.fromApi(json['dietary_preference'] as String?),
        restrictions: (json['restrictions'] as List<dynamic>? ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        updatedAt: json['updated_at'] as String,
      );
}

/// Mirrors `NutritionBaselineOut` — the full confirmed baseline, as returned
/// by `GET /users/me/nutrition-baseline` and by a successful confirm.
class NutritionBaseline {
  const NutritionBaseline({
    required this.dailyCalories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.source,
    required this.goalType,
    required this.weightChangeRateKgPerWeek,
    required this.calculatedAt,
    required this.confirmedAt,
  });

  final int dailyCalories;
  final int proteinG;
  final int carbsG;
  final int fatG;

  /// Raw backend value (`"calculated"` / `"manual_override"`) — never shown
  /// verbatim; the Profile screen maps this to friendly German copy.
  final String source;
  final GoalType? goalType;
  final double? weightChangeRateKgPerWeek;
  final String calculatedAt;
  final String? confirmedAt;

  bool get isCalculated => source == 'calculated';

  factory NutritionBaseline.fromJson(Map<String, dynamic> json) => NutritionBaseline(
        dailyCalories: (json['daily_calories'] as num).toInt(),
        proteinG: (json['protein_g'] as num).toInt(),
        carbsG: (json['carbs_g'] as num).toInt(),
        fatG: (json['fat_g'] as num).toInt(),
        source: json['source'] as String,
        goalType: GoalType.fromApi(json['goal_type'] as String?),
        weightChangeRateKgPerWeek: (json['weight_change_rate_kg_per_week'] as num?)?.toDouble(),
        calculatedAt: json['calculated_at'] as String,
        confirmedAt: json['confirmed_at'] as String?,
      );
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/onboarding_models.dart';

/// Repository for the three personal, per-user canonical records that
/// `POST /onboarding/{workspace_id}/complete` requires to already exist
/// (see `savvy/domain/onboarding/router.py::complete_onboarding`):
///
///  * `PUT  /users/me/body-profile`                  (full-replace upsert)
///  * `PUT  /users/me/dietary-profile`                (full-replace upsert)
///  * `POST /users/me/nutrition-baseline/calculate`   (preview — never persists)
///  * `POST /users/me/nutrition-baseline/confirm`     (persists the confirmed baseline)
///
/// All four are personal/user-scoped — identity comes from the Bearer
/// token, there is no `workspace_id` in any of these paths (see
/// `savvy/domain/profile/router.py` and `savvy/domain/nutrition/router.py`
/// module docstrings for the ownership rationale).
///
/// Kept together in one onboarding-scoped repository, rather than split
/// into separate "profile"/"nutrition" feature modules, because today
/// they are only ever written from inside the onboarding funnel — no
/// Settings screen edits them yet. A future SPEC that adds one can promote
/// this into its own feature folder at that point without touching this
/// funnel's call sites (same reasoning `finance_repository.dart` already
/// documents for its own endpoints).
class OnboardingPrerequisitesRepository {
  const OnboardingPrerequisitesRepository(this._client);

  final ApiClient _client;

  /// `PUT /users/me/body-profile`. Full replace — every field is required,
  /// matching `BodyProfileIn` on the backend exactly. `calculationSex` is
  /// the POL-57 pre-beta pass addition — a calculator-only physiological
  /// input, never derived from `CharacterVariant`.
  Future<void> saveBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) async {
    await _client.putObject(
      '/users/me/body-profile',
      body: {
        'age': age,
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'activity_level': activityLevel.apiValue,
        'calculation_sex': calculationSex.apiValue,
      },
    );
  }

  /// `PUT /users/me/dietary-profile`. POL-57 Phase 5: [restrictions] is now
  /// genuinely collected by the Safety screen and sent as-is — an empty
  /// list is a real, explicit "Keine" answer, not a placeholder (see
  /// `OnboardingDraft.restrictions`'s doc comment).
  Future<void> saveDietaryProfile(
    DietaryPreference preference, {
    List<String> restrictions = const <String>[],
  }) async {
    await _client.putObject(
      '/users/me/dietary-profile',
      body: {
        'dietary_preference': preference.apiValue,
        'restrictions': restrictions,
      },
    );
  }

  /// `POST /users/me/nutrition-baseline/calculate`. Reads age/height/
  /// weight/activity from the already-saved body profile server-side —
  /// this call sends only the goal, never re-sends body-profile fields
  /// (there is no client-side calorie/macro formula here at all; the
  /// backend's `calculate_baseline` is the only source of these numbers).
  Future<NutritionBaselinePreview> calculateBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) async {
    final json = await _client.postObject(
      '/users/me/nutrition-baseline/calculate',
      body: {
        'goal_type': goalType.apiValue,
        if (weightChangeRateKgPerWeek != null)
          'weight_change_rate_kg_per_week': weightChangeRateKgPerWeek,
      },
    );
    return NutritionBaselinePreview.fromJson(json);
  }

  /// `POST /users/me/nutrition-baseline/confirm` (POL-57 calculator v2
  /// contract). This app NEVER submits calories/macros directly any more —
  /// [calorieAdjustmentKcal] is a small, bounded, signed offset from the
  /// preview's own `dailyCalories` (the "Dein Kalorienziel" screen's -50/
  /// +50 control), and the backend re-derives the authoritative preview
  /// from the current body profile, applies the adjustment, clamps to the
  /// safe floor, and recalculates protein/carbs/fat from that final target
  /// itself — see `savvy.domain.nutrition.calculator.adjust_confirmed_
  /// target` on the backend. This method's return value is therefore
  /// always the server's own figures, never an echo of what was sent.
  Future<ConfirmedBaseline> confirmBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) async {
    final json = await _client.postObject(
      '/users/me/nutrition-baseline/confirm',
      body: {
        'goal_type': goalType.apiValue,
        'calorie_adjustment': calorieAdjustmentKcal,
        if (weightChangeRateKgPerWeek != null)
          'weight_change_rate_kg_per_week': weightChangeRateKgPerWeek,
        'body_profile_updated_at': preview.bodyProfileUpdatedAt,
      },
    );
    return ConfirmedBaseline(
      dailyCalories: (json['daily_calories'] as num).toInt(),
      proteinG: (json['protein_g'] as num).toInt(),
      carbsG: (json['carbs_g'] as num).toInt(),
      fatG: (json['fat_g'] as num).toInt(),
    );
  }
}

final onboardingPrerequisitesRepositoryProvider =
    Provider<OnboardingPrerequisitesRepository>(
  (ref) => OnboardingPrerequisitesRepository(ref.watch(apiClientProvider)),
);

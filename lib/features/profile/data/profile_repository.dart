import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/models/auth_models.dart';
import '../models/profile_models.dart';

/// Repository for the personal, user-global Profile screen (SPEC-015A).
///
/// Every endpoint here is identified by the Bearer token alone — there is
/// no `workspace_id` anywhere in this file, and no method accepts one. This
/// is a hard guardrail: Profile is account configuration, not workspace
/// data (see `savvy/domain/profile/router.py` /
/// `savvy/domain/nutrition/router.py` module docstrings), so switching
/// workspaces must never affect anything this repository returns.
///
/// Reuses [AuthRepository] for identity (`GET`/`PATCH /auth/me`) rather
/// than duplicating that wire logic — those endpoints belong to `/auth`,
/// not `/users/me`, and are already implemented there correctly.
///
/// `GET` methods for body profile / dietary profile / nutrition baseline
/// return `null` on a 404 rather than throwing — that is the backend's
/// truthful "not set yet" answer, not a failure (see each method's doc).
/// Any other failure (network, 5xx, 422) propagates as an [ApiException]
/// so the caller can tell "legitimately absent" apart from "couldn't load".
class ProfileRepository {
  const ProfileRepository(this._client, this._authRepository);

  final ApiClient _client;
  final AuthRepository _authRepository;

  Future<AuthUser> getCurrentUser() => _authRepository.getCurrentUser();

  Future<AuthUser> updateDisplayName(String displayName) =>
      _authRepository.updateDisplayName(displayName);

  /// `GET /users/me/body-profile`. `null` if the user has never set one.
  Future<BodyProfile?> getBodyProfile() async {
    try {
      final json = await _client.getObject('/users/me/body-profile');
      return BodyProfile.fromJson(json);
    } on ApiException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// `PUT /users/me/body-profile`. Full replace — every field is required,
  /// matching `BodyProfileIn` on the backend exactly. Deliberately does
  /// NOT touch the nutrition baseline: an existing confirmed target stays
  /// exactly as it was until the user explicitly recalculates and confirms
  /// again (CTO decision — no auto-overwrite after a body-profile edit).
  Future<BodyProfile> putBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) async {
    final json = await _client.putObject(
      '/users/me/body-profile',
      body: {
        'age': age,
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'activity_level': activityLevel.apiValue,
        'calculation_sex': calculationSex.apiValue,
      },
    );
    return BodyProfile.fromJson(json);
  }

  /// `GET /users/me/dietary-profile`. `null` if the user has never set one.
  Future<DietaryProfile?> getDietaryProfile() async {
    try {
      final json = await _client.getObject('/users/me/dietary-profile');
      return DietaryProfile.fromJson(json);
    } on ApiException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// `PUT /users/me/dietary-profile`. Full replace, matching
  /// `DietaryProfileIn` exactly.
  Future<DietaryProfile> putDietaryProfile({
    required DietaryPreference dietaryPreference,
    required List<String> restrictions,
  }) async {
    final json = await _client.putObject(
      '/users/me/dietary-profile',
      body: {
        'dietary_preference': dietaryPreference.apiValue,
        'restrictions': restrictions,
      },
    );
    return DietaryProfile.fromJson(json);
  }

  /// `GET /users/me/nutrition-baseline`. `null` if nothing has ever been
  /// confirmed.
  Future<NutritionBaseline?> getNutritionBaseline() async {
    try {
      final json = await _client.getObject('/users/me/nutrition-baseline');
      return NutritionBaseline.fromJson(json);
    } on ApiException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// `POST /users/me/nutrition-baseline/calculate`. Reads age/height/
  /// weight/activity from the already-saved body profile server-side; this
  /// call sends only the goal. Never persists — see
  /// [confirmNutritionBaseline] for the explicit confirm step.
  Future<NutritionBaselinePreview> calculateNutritionBaseline({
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

  /// `POST /users/me/nutrition-baseline/confirm`. Persists exactly the
  /// figures [preview] displayed, plus the body-profile version marker it
  /// was calculated from — the backend rejects with 409
  /// ([ApiException.isConflict]) if the body profile has changed since,
  /// rather than silently recalculating (SPEC-015A race protection). The
  /// caller must not retry on a 409; it must force a fresh calculate and
  /// require the user to review + confirm again.
  /// POL-57 calculator v2: this app never submits calories/macros directly
  /// any more — [calorieAdjustmentKcal] is the "Ziel neu berechnen"
  /// sheet's own bounded -50/+50 adjustment relative to [preview]'s
  /// `dailyCalories`; the backend derives and persists the final adjusted
  /// target/macros itself.
  Future<NutritionBaseline> confirmNutritionBaseline({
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
    return NutritionBaseline.fromJson(json);
  }

  /// `GET /users/me/experience-profile` (POL-57). `null` on a 404 — that is
  /// the backend's truthful "no row created yet" answer, not a failure (the
  /// row is created lazily by the first [patchExperienceProfile] call).
  Future<UserExperienceProfile?> getExperienceProfile() async {
    try {
      final json = await _client.getObject('/users/me/experience-profile');
      return UserExperienceProfile.fromJson(json);
    } on ApiException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// `PATCH /users/me/experience-profile` (POL-57). Partial update — only
  /// the parameters actually supplied are sent, so calling this with just
  /// [characterVariant] can never clobber an already-chosen
  /// [primaryGoal]/[nutritionPersonalizationEnabled]. An explicit `false`
  /// for [nutritionPersonalizationEnabled] IS sent (Dart's `!= null` check
  /// treats `false` as a real, supplied value, never as "omitted") — that
  /// is exactly what lets "declined" reach the backend at all.
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) async {
    final json = await _client.patchObject(
      '/users/me/experience-profile',
      body: {
        if (characterVariant != null)
          'character_variant': characterVariant.apiValue,
        if (primaryGoal != null) 'primary_goal': primaryGoal.apiValue,
        if (nutritionPersonalizationEnabled != null)
          'nutrition_personalization_enabled': nutritionPersonalizationEnabled,
      },
    );
    return UserExperienceProfile.fromJson(json);
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(
    ref.watch(apiClientProvider),
    ref.watch(authRepositoryProvider),
  ),
);

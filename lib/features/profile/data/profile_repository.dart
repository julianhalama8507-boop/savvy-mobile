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
  }) async {
    final json = await _client.putObject(
      '/users/me/body-profile',
      body: {
        'age': age,
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'activity_level': activityLevel.apiValue,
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
  Future<NutritionBaseline> confirmNutritionBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) async {
    final json = await _client.postObject(
      '/users/me/nutrition-baseline/confirm',
      body: {
        'daily_calories': preview.dailyCalories,
        'protein_g': preview.proteinG,
        'carbs_g': preview.carbsG,
        'fat_g': preview.fatG,
        'goal_type': goalType.apiValue,
        if (weightChangeRateKgPerWeek != null)
          'weight_change_rate_kg_per_week': weightChangeRateKgPerWeek,
        'body_profile_updated_at': preview.bodyProfileUpdatedAt,
      },
    );
    return NutritionBaseline.fromJson(json);
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(
    ref.watch(apiClientProvider),
    ref.watch(authRepositoryProvider),
  ),
);

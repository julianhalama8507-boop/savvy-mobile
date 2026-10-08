import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/api_client.dart';
import '../models/northstar_meal_models.dart';

/// Backend access for the Northstar Meal Surface.
///
///  * `GET  /northstar-meals/{ws}/day?date=`            (read-only)
///  * `POST /northstar-meals/{ws}/horizon/ensure`       (plan the future days, ONE call)
///  * `POST /northstar-meals/{ws}/ensure`               (decide + persist ONE meal)
///  * `POST /northstar-meals/{ws}/{plan}/refresh`
///  * `POST /northstar-meals/{ws}/{plan}/edit`
///  * `GET  /northstar-meals/{ws}/{plan}/lines/{pos}/swap-candidates`
///  * `GET|PUT /users/me/meal-prep`
///
/// Done stays `POST /meals/{ws}/{plan}/done` (the one atomic, idempotent
/// completion) - see `TodayRepository.markMealDone`.
class NorthstarMealRepository {
  const NorthstarMealRepository(this._client);

  final ApiClient _client;

  Future<MealDay> fetchDay(String workspaceId, String date) async {
    final json = await _client.getObject(
      '/northstar-meals/$workspaceId/day',
      query: {'date': date},
    );
    return MealDay.fromJson(json);
  }

  /// Plans every still-empty slot of the FUTURE days of the horizon in one
  /// bounded, idempotent backend call (deterministic - no AI) and returns the
  /// horizon as the server sees it (its business day included).
  Future<EnsuredHorizon> ensureHorizon(String workspaceId) async {
    final json = await _client.postObject(
      '/northstar-meals/$workspaceId/horizon/ensure',
      body: const {'days': 6},
    );
    return EnsuredHorizon.fromJson(json);
  }

  Future<MealSlotState> ensureSlot(
    String workspaceId, {
    required String date,
    required MealSlotKind slot,
  }) async {
    final json = await _client.postObject(
      '/northstar-meals/$workspaceId/ensure',
      body: {'date': date, 'slot': slot.wire},
    );
    return MealSlotState.fromJson(json);
  }

  Future<MealRefreshResult> refresh(
    String workspaceId,
    String planId, {
    String? expectedVariantId,
  }) async {
    final json = await _client.postObject(
      '/northstar-meals/$workspaceId/$planId/refresh',
      body: {if (expectedVariantId != null) 'expected_variant_id': expectedVariantId},
    );
    return MealRefreshResult.fromJson(json);
  }

  Future<MealEditResult> edit(
    String workspaceId,
    String planId, {
    required MealEditMode mode,
    required List<MealEditChange> changes,
    String? expectedVariantId,
    bool confirmLimited = false,
  }) async {
    final json = await _client.postObject(
      '/northstar-meals/$workspaceId/$planId/edit',
      body: {
        'mode': mode.wire,
        'changes': [for (final c in changes) c.toJson()],
        if (expectedVariantId != null) 'expected_variant_id': expectedVariantId,
        'confirm_limited': confirmLimited,
      },
    );
    return MealEditResult.fromJson(json);
  }

  Future<List<SwapCandidate>> swapCandidates(
    String workspaceId,
    String planId,
    int position,
  ) async {
    final json = await _client.getObject(
      '/northstar-meals/$workspaceId/$planId/lines/$position/swap-candidates',
    );
    final list = json['candidates'];
    if (list is! List) throw const FormatException('Missing "candidates"');
    return List.unmodifiable(list.map(SwapCandidate.fromJson));
  }

  Future<MealPrepSettings> fetchMealPrep() async =>
      MealPrepSettings.fromJson(await _client.getObject('/users/me/meal-prep'));

  Future<MealPrepSettings> saveMealPrep({
    required bool enabled,
    required int lunchFollowUpDays,
  }) async {
    final json = await _client.putObject(
      '/users/me/meal-prep',
      body: {'enabled': enabled, 'lunch_follow_up_days': lunchFollowUpDays},
    );
    return MealPrepSettings.fromJson(json);
  }
}

final northstarMealRepositoryProvider = Provider<NorthstarMealRepository>(
  (ref) => NorthstarMealRepository(ref.watch(apiClientProvider)),
);

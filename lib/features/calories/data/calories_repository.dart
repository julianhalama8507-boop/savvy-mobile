import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/calories_models.dart';
import '../models/food_search_models.dart';

/// Repository for today's individual calorie-log rows.
///
/// SPEC-011F root-cause fix: the previous revision of this repository
/// called `/calories/{workspace_id}/...`, a contract that never existed on
/// the active backend — see `savvy/domain/nutrition/router.py`'s module
/// docstring for the full analysis. The real, already-working endpoints:
///
///  * `POST   /nutrition/{workspace_id}/log`
///  * `GET    /nutrition/{workspace_id}/log?date=YYYY-MM-DD`
///  * `DELETE /nutrition/{workspace_id}/log/{entry_id}`
///
/// This repository owns *individual log rows* only. The daily calorie/macro
/// aggregate stays the responsibility of `TodayRepository.fetchToday` — see
/// `CaloriesLogController` for how the two are kept in sync after a write.
class CaloriesRepository {
  const CaloriesRepository(this._client);

  final ApiClient _client;

  Future<List<CalorieLogEntry>> fetchTodayLogs(String workspaceId) async {
    final today = DateTime.now();
    final dateParam = '${today.year.toString().padLeft(4, '0')}-'
        '${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';
    final json = await _client.getList(
      '/nutrition/$workspaceId/log',
      query: {'date': dateParam},
    );
    return json
        .map((e) => CalorieLogEntry.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<CalorieLogEntry> logFood(
    String workspaceId,
    FoodLogRequest request,
  ) async {
    final json = await _client.postObject(
      '/nutrition/$workspaceId/log',
      body: request.toJson(),
    );
    return CalorieLogEntry.fromJson(json);
  }

  Future<void> deleteLog(String workspaceId, String logId) =>
      _client.delete('/nutrition/$workspaceId/log/$logId');

  /// Catalog-based food logging (SPEC-015C) — `POST
  /// /nutrition/{workspace_id}/logs/from-food`. Deliberately takes a
  /// [LogFromFoodRequest], never kcal/macro fields: the backend re-resolves
  /// `provider`/`externalId` and computes the persisted nutrition itself
  /// (see that model's header for the hard source-of-truth rule).
  Future<CalorieLogEntry> logFromFood(
    String workspaceId,
    LogFromFoodRequest request,
  ) async {
    final json = await _client.postObject(
      '/nutrition/$workspaceId/logs/from-food',
      body: request.toJson(),
    );
    return CalorieLogEntry.fromJson(json);
  }

  /// Sends a free-text (or, once real audio capture lands, transcribed
  /// voice) description of a meal to the AI Gateway's nutrition-log-draft
  /// endpoint (`savvy/domain/ai/router.py::extract_nutrition_log_draft`,
  /// POL-57 pre-beta pass) and returns the resulting READ-ONLY estimate.
  ///
  /// This never persists a log entry — the response is a draft for the
  /// user to review/edit, then confirm via the existing [logFood].
  Future<NutritionLogDraftResult> extractNutritionLogDraft(
    String workspaceId,
    String transcript,
  ) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/nutrition-log-draft/extract',
      body: {'transcript': transcript},
    );
    return NutritionLogDraftResult.fromJson(json);
  }
}

final caloriesRepositoryProvider = Provider<CaloriesRepository>(
  (ref) => CaloriesRepository(ref.watch(apiClientProvider)),
);

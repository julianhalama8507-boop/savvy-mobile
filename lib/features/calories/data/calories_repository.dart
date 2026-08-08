import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/calories_models.dart';

/// Repository for the SPEC-011B Phase 1 calories domain.
///
/// Endpoints, as implemented by `savvy/api/v1/routers/calories.py`:
///  * `POST   /calories/{workspace_id}/log`
///  * `GET    /calories/{workspace_id}/logs`
///  * `DELETE /calories/{workspace_id}/logs/{log_id}`
///  * `GET    /calories/{workspace_id}/recent`
///
/// This repository owns *individual log rows* only. The daily calorie/macro
/// aggregate stays the responsibility of `TodayRepository.fetchToday` — see
/// `CaloriesLogController` for how the two are kept in sync after a write.
class CaloriesRepository {
  const CaloriesRepository(this._client);

  final ApiClient _client;

  Future<List<CalorieLogEntry>> fetchTodayLogs(String workspaceId) async {
    final json = await _client.getList('/calories/$workspaceId/logs');
    return json
        .map((e) => CalorieLogEntry.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<CalorieLogEntry> logFood(
    String workspaceId,
    FoodLogRequest request,
  ) async {
    final json = await _client.postObject(
      '/calories/$workspaceId/log',
      body: request.toJson(),
    );
    return CalorieLogEntry.fromJson(json);
  }

  Future<void> deleteLog(String workspaceId, int logId) =>
      _client.delete('/calories/$workspaceId/logs/$logId');

  /// Recently logged, quickly re-loggable products. Not yet used by any
  /// Phase 1 screen — the repository method exists so the scan / 1-tap
  /// relog flow (a later phase) doesn't need a new round of backend/client
  /// wiring on top of this one.
  Future<List<RecentLoggableProduct>> fetchRecent(
    String workspaceId, {
    int limit = 8,
  }) async {
    final json = await _client.getList(
      '/calories/$workspaceId/recent',
      query: {'limit': limit},
    );
    return json
        .map((e) => RecentLoggableProduct.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }
}

final caloriesRepositoryProvider = Provider<CaloriesRepository>(
  (ref) => CaloriesRepository(ref.watch(apiClientProvider)),
);

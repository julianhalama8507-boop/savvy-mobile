import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/today_models.dart';

/// Repository for the Today (North Star) domain.
///
/// Endpoints (verified against the FastAPI routers):
///  * `GET  /today/{workspace_id}`
///  * `POST /meals/{workspace_id}/{plan_id}/done`  (the Magic Tap)
///  * `POST /meals/{workspace_id}/{plan_id}/skip`
///  * `POST /meals/{workspace_id}/{plan_id}/reroll`
class TodayRepository {
  const TodayRepository(this._client);

  final ApiClient _client;

  Future<TodayResponse> fetchToday(String workspaceId) async {
    final json = await _client.getObject('/today/$workspaceId');
    return TodayResponse.fromJson(json);
  }

  /// The Magic Tap: one tap updates calories, inventory and the plan
  /// atomically on the backend (Principle 3).
  Future<MagicTapResult> markMealDone(String workspaceId, int planId) async {
    final json = await _client.postObject('/meals/$workspaceId/$planId/done');
    return MagicTapResult.fromJson(json);
  }

  Future<MealPlanItem> skipMeal(String workspaceId, int planId) async {
    final json = await _client.postObject('/meals/$workspaceId/$planId/skip');
    return MealPlanItem.fromJson(json);
  }

  Future<MealPlanItem> rerollMeal(String workspaceId, int planId) async {
    final json =
        await _client.postObject('/meals/$workspaceId/$planId/reroll');
    return MealPlanItem.fromJson(json);
  }
}

final todayRepositoryProvider = Provider<TodayRepository>(
  (ref) => TodayRepository(ref.watch(apiClientProvider)),
);

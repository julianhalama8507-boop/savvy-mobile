import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/today_models.dart';

/// Repository for the Today (North Star) domain.
///
/// Endpoints (verified against the FastAPI routers):
///  * `GET  /today/{workspace_id}`
///  * `POST /meals/{workspace_id}/{plan_id}/done`  (the Magic Tap)
///
/// SPEC-016A: `skipMeal`/`rerollMeal` were removed — they called
/// `POST /meals/{workspace_id}/{plan_id}/skip` and `.../reroll`, which the
/// active `savvy/domain/meals/router.py` has never actually exposed (its
/// own docstring: "no recipe engine, no recommendation logic, no
/// skip/reroll endpoints"). Those calls would 404 in production; nothing
/// added a backend endpoint to match them, per the approved SPEC-016 plan
/// — the new deterministic Next Best Action has no "pool" to reroll from,
/// so a reroll affordance does not belong on it either.
class TodayRepository {
  const TodayRepository(this._client);

  final ApiClient _client;

  Future<TodayResponse> fetchToday(String workspaceId) async {
    final json = await _client.getObject('/today/$workspaceId');
    return TodayResponse.fromJson(json);
  }

  /// The Magic Tap: one tap updates calories, inventory (SPEC-016B: a
  /// linked recipe now really deducts, servings-scaled, FEFO, unit-safe)
  /// and the plan atomically on the backend (Principle 3). `planId` is a
  /// `MealPlanItem.id` UUID string, matching every other id in this file.
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) async {
    final json = await _client.postObject('/meals/$workspaceId/$planId/done');
    return MagicTapResult.fromJson(json);
  }
}

final todayRepositoryProvider = Provider<TodayRepository>(
  (ref) => TodayRepository(ref.watch(apiClientProvider)),
);

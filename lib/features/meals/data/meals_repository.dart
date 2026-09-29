import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/meal_plan_models.dart';

/// Repository for the meal-planning domain (`savvy/domain/meals/router.py`).
///
///  * `GET  /meals/{ws}?start_date=&end_date=` — the date-range read
///    (POL-57 P0E; previously missing entirely).
///  * `POST /meals/{ws}/weekly-plan`           — the Weekly Planner's
///    decision engine (POL-57 P0E).
class MealsRepository {
  const MealsRepository(this._client);

  final ApiClient _client;

  Future<List<MealPlanItem>> fetchMealPlan(
    String workspaceId, {
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final json = await _client.getList(
      '/meals/$workspaceId',
      query: {
        'start_date': _dateOnly(startDate),
        'end_date': _dateOnly(endDate),
      },
    );
    return json
        .map((i) => MealPlanItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// Generates a real weekly plan — saved recipes first, then the static
  /// starter catalog (imported as needed server-side) — and creates real
  /// `MealPlanItem` rows via the same canonical write path manual planning
  /// uses. Never overwrites an existing planned meal; see
  /// [WeeklyPlanResult.conflicts].
  Future<WeeklyPlanResult> generateWeeklyPlan(
    String workspaceId, {
    required WeeklyPlanMode mode,
    required WeeklyPlanDietary dietary,
    DateTime? startDate,
  }) async {
    final json = await _client.postObject(
      '/meals/$workspaceId/weekly-plan',
      body: {
        'mode': mode.apiValue,
        'dietary': dietary.apiValue,
        if (startDate != null) 'start_date': _dateOnly(startDate),
      },
    );
    return WeeklyPlanResult.fromJson(json);
  }

  String _dateOnly(DateTime date) => date.toIso8601String().split('T').first;
}

final mealsRepositoryProvider = Provider<MealsRepository>(
  (ref) => MealsRepository(ref.watch(apiClientProvider)),
);

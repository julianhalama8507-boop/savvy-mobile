import 'package:flutter_test/flutter_test.dart';

import 'package:savvy/features/today/models/today_models.dart';

void main() {
  test('TodayResponse parses the backend TodayOut payload', () {
    final json = <String, dynamic>{
      'workspace_id': 'default-workspace',
      'date': '2026-07-15',
      'day_state': 'LUNCH_PENDING',
      'recommendation': {
        'plan_id': 12,
        'slot': 'lunch',
        'recipe': {
          'id': 3,
          'name': 'Linsen-Bowl',
          'meal_type': 'lunch',
          'kcal': 620,
          'minutes': 25,
          'steps_text': 'Linsen kochen. Gemüse anbraten. Mischen.',
          'tags': 'high-protein',
        },
        'reason': '⏳ nutzt ablaufende Zutaten',
      },
      'tiles': [
        {'key': 'budget', 'label': 'Budget übrig', 'value': '112.40 €', 'hint': '7.49 €/Tag'},
        {'key': 'calories', 'label': 'Kalorien heute', 'value': '820 / 2300', 'hint': 'im Rahmen'},
        {'key': 'expiry', 'label': 'Läuft bald ab', 'value': '2', 'hint': 'Quark'},
        {'key': 'shopping', 'label': 'Einkauf offen', 'value': '5', 'hint': '≈ 14.20 €'},
      ],
      'macros': {
        'total': 820.0,
        'goal': 2300,
        'remaining': 1480.0,
        'pct': 35.7,
        'over': false,
        'carbs': 92.0,
        'protein': 48.0,
        'fat': 22.0,
        'carbs_goal': 280,
        'protein_goal': 140,
        'fat_goal': 75,
      },
      // SPEC-012A: MealPlanItem.id / .recipe_id are real backend UUID
      // strings (savvy.domain.meals.schemas.MealPlanItemOut), not ints —
      // this fixture used to encode a mismatched shape from before any
      // recipe domain existed (recipe_id was always hardcoded null then, so
      // the type never actually got exercised).
      'plan': [
        {
          'id': '11111111-1111-1111-1111-111111111111',
          'date': '2026-07-15',
          'slot': 'breakfast',
          'recipe_id': '33333333-3333-3333-3333-333333333333',
          'status': 'done',
          'planned_kcal': 450,
        },
        {
          'id': '22222222-2222-2222-2222-222222222222',
          'date': '2026-07-15',
          'slot': 'lunch',
          'recipe_id': '33333333-3333-3333-3333-333333333333',
          'status': 'pending',
          'planned_kcal': 620,
        },
      ],
    };

    final today = TodayResponse.fromJson(json);

    expect(today.workspaceId, 'default-workspace');
    expect(today.dayState, 'LUNCH_PENDING');
    expect(today.dayComplete, isFalse);
    expect(today.recommendation.hasRecommendation, isTrue);
    expect(today.recommendation.recipe!.name, 'Linsen-Bowl');
    expect(today.recommendation.recipe!.minutes, 25);
    expect(today.tiles, hasLength(4));
    expect(today.tiles.first.key, 'budget');
    expect(today.macros.proteinGoal, 140);
    expect(today.plan[1].isPending, isTrue);

    // Round-trip stays lossless for the fields the client uses.
    final roundTrip = TodayResponse.fromJson(today.toJson());
    expect(roundTrip.recommendation.planId, 12);
    expect(roundTrip.macros.total, 820.0);
  });

  test('MagicTapResult parses the /done response', () {
    // SPEC-016B: `plan_id` is a `MealPlanItem.id` UUID string on the real
    // backend (`meals/schemas.py::MagicTapResult.plan_id: str`) — this
    // fixture previously (incorrectly) used an int, which the old,
    // never-actually-exercised `_asInt` parsing masked.
    final result = MagicTapResult.fromJson({
      'plan_id': '3ea712b7-fcef-4ab7-96bc-305515cddc16',
      'status': 'done',
      'logged_kcal': 620.0,
      'deductions': [
        {'key': 'linsen', 'requested': 150.0, 'deducted': 150.0},
      ],
    });

    expect(result.planId, '3ea712b7-fcef-4ab7-96bc-305515cddc16');
    expect(result.status, 'done');
    expect(result.loggedKcal, 620.0);
    expect(result.deductions.single.key, 'linsen');
  });
}

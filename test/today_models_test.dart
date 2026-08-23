import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/today/models/today_models.dart';

/// SPEC-016A — parsing tests for `NextBestAction` / `TodayResponse`.
///
/// Covers: each known candidate type, a null action, and the
/// forward/backward-compatibility rule that an unsupported `type` must
/// degrade gracefully (return `null`) rather than crash the whole Today
/// parse.

Map<String, dynamic> _todayJson({Map<String, dynamic>? nextBestAction}) => {
      'workspace_id': 'ws-1',
      'date': '2026-08-22',
      'day_state': 'IN_PROGRESS',
      'recommendation': {
        'plan_id': null,
        'slot': null,
        'recipe': null,
        'reason': null,
      },
      'next_best_action': nextBestAction,
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0,
        'goal': 2000,
        'remaining': 2000.0,
        'pct': 0.0,
        'over': false,
        'carbs': 0.0,
        'protein': 0.0,
        'fat': 0.0,
        'carbs_goal': 200,
        'protein_goal': 150,
        'fat_goal': 67,
      },
      'plan': <dynamic>[],
    };

void main() {
  group('NextBestAction.fromJson', () {
    test('parses an expiry action', () {
      final action = NextBestAction.fromJson({
        'type': 'expiry',
        'title': 'Magerquark heute verbrauchen',
        'reason': 'Läuft morgen ab.',
        'reason_facts': {
          'count': 1,
          'item_names': ['Magerquark'],
          'nearest_days_until_expiry': 1,
        },
        'action': {'destination': 'kitchen', 'item_ids': [42]},
      });

      expect(action, isNotNull);
      expect(action!.type, NextBestActionType.expiry);
      expect(action.title, 'Magerquark heute verbrauchen');
      expect(action.reason, 'Läuft morgen ab.');
      expect(action.reasonFacts.count, 1);
      expect(action.reasonFacts.itemNames, ['Magerquark']);
      expect(action.reasonFacts.nearestDaysUntilExpiry, 1);
      expect(action.action.destination, NextBestActionDestination.kitchen);
      expect(action.action.itemIds, [42]);
    });

    test('parses a shopping_shortfall action', () {
      final action = NextBestAction.fromJson({
        'type': 'shopping_shortfall',
        'title': 'Milch für heute einkaufen',
        'reason': 'Fehlt für dein geplantes Abendessen.',
        'reason_facts': {
          'count': 1,
          'item_names': ['Milch'],
          'recipe_names': ['Abendessen'],
        },
        'action': {'destination': 'shopping', 'item_ids': <dynamic>[]},
      });

      expect(action!.type, NextBestActionType.shoppingShortfall);
      expect(action.reasonFacts.recipeNames, ['Abendessen']);
      expect(action.action.destination, NextBestActionDestination.shopping);
      expect(action.action.itemIds, isEmpty);
    });

    test('parses a nutrition_gap action', () {
      final action = NextBestAction.fromJson({
        'type': 'nutrition_gap',
        'title': '58 g Protein offen',
        'reason': 'Dein heutiges Proteinziel ist noch deutlich offen.',
        'reason_facts': {'remaining_protein_g': 58.0},
        'action': {'destination': 'nutrition', 'item_ids': <dynamic>[]},
      });

      expect(action!.type, NextBestActionType.nutritionGap);
      expect(action.reasonFacts.remainingProteinG, 58.0);
      expect(action.action.destination, NextBestActionDestination.nutrition);
    });

    test('a null action parses to null', () {
      expect(NextBestAction.fromJson(null), isNull);
    });

    test('an unsupported type parses to null instead of throwing', () {
      final action = NextBestAction.fromJson({
        'type': 'some_future_candidate_type',
        'title': 'Should be ignored',
        'reason': '...',
        'reason_facts': <String, dynamic>{},
        'action': {'destination': 'kitchen', 'item_ids': <dynamic>[]},
      });
      expect(action, isNull);
    });
  });

  group('TodayResponse.fromJson with next_best_action', () {
    test('a present next_best_action parses through', () {
      final response = TodayResponse.fromJson(_todayJson(nextBestAction: {
        'type': 'expiry',
        'title': 'Magerquark heute verbrauchen',
        'reason': 'Läuft heute ab.',
        'reason_facts': {'count': 1, 'item_names': ['Magerquark']},
        'action': {'destination': 'kitchen', 'item_ids': [1]},
      }));

      expect(response.nextBestAction, isNotNull);
      expect(response.nextBestAction!.type, NextBestActionType.expiry);
    });

    test('a missing next_best_action key parses to null, not a crash', () {
      final response = TodayResponse.fromJson(_todayJson());
      expect(response.nextBestAction, isNull);
      // The rest of the response still parses normally.
      expect(response.workspaceId, 'ws-1');
      expect(response.macros.goal, 2000);
    });

    test(
        'an unsupported next_best_action type does not crash the whole '
        'Today parse — the rest of the response still parses', () {
      final response = TodayResponse.fromJson(_todayJson(nextBestAction: {
        'type': 'a_type_this_build_does_not_know',
        'title': 'x',
        'reason': 'y',
        'reason_facts': <String, dynamic>{},
        'action': {'destination': 'kitchen', 'item_ids': <dynamic>[]},
      }));

      expect(response.nextBestAction, isNull);
      expect(response.workspaceId, 'ws-1');
      expect(response.dayState, 'IN_PROGRESS');
      expect(response.macros.goal, 2000);
    });

    test('legacy recommendation stays empty and harmless alongside a real '
        'next_best_action', () {
      final response = TodayResponse.fromJson(_todayJson(nextBestAction: {
        'type': 'nutrition_gap',
        'title': '58 g Protein offen',
        'reason': 'Dein heutiges Proteinziel ist noch deutlich offen.',
        'reason_facts': {'remaining_protein_g': 58.0},
        'action': {'destination': 'nutrition', 'item_ids': <dynamic>[]},
      }));

      expect(response.recommendation.hasRecommendation, isFalse);
      expect(response.nextBestAction, isNotNull);
    });
  });

  group('SPEC-016B: planned_meal parsing', () {
    test('parses a planned_meal action with plan_id/recipe_id and no synergy', () {
      final action = NextBestAction.fromJson({
        'type': 'planned_meal',
        'title': 'Koche heute Bolognese',
        'reason': 'Alles dafür ist bereits da.',
        'reason_facts': {
          'recipe_name': 'Bolognese',
          'expiring_item_names': null,
        },
        'action': {
          'destination': 'today',
          'item_ids': <dynamic>[],
          'plan_id': 'plan-uuid-1',
          'recipe_id': 'recipe-uuid-1',
        },
      });

      expect(action, isNotNull);
      expect(action!.type, NextBestActionType.plannedMeal);
      expect(action.reasonFacts.recipeName, 'Bolognese');
      expect(action.reasonFacts.expiringItemNames, isNull);
      expect(action.action.destination, NextBestActionDestination.today);
      expect(action.action.planId, 'plan-uuid-1');
      expect(action.action.recipeId, 'recipe-uuid-1');
    });

    test('parses a planned_meal action with expiry synergy facts', () {
      final action = NextBestAction.fromJson({
        'type': 'planned_meal',
        'title': 'Koche heute Bolognese',
        'reason': 'Alles dafür ist da und Magerquark läuft heute ab.',
        'reason_facts': {
          'recipe_name': 'Bolognese',
          'expiring_item_names': ['Magerquark'],
        },
        'action': {
          'destination': 'today',
          'item_ids': <dynamic>[],
          'plan_id': 'plan-uuid-2',
          'recipe_id': 'recipe-uuid-2',
        },
      });

      expect(action!.reasonFacts.expiringItemNames, ['Magerquark']);
    });

    test('an action missing plan_id/recipe_id parses those as null, not a crash', () {
      final action = NextBestAction.fromJson({
        'type': 'expiry',
        'title': 'X',
        'reason': 'Y',
        'reason_facts': <String, dynamic>{},
        'action': {'destination': 'kitchen', 'item_ids': [1]},
      });

      expect(action!.action.planId, isNull);
      expect(action.action.recipeId, isNull);
    });
  });

  group('SPEC-016C: recipe_suggestion parsing', () {
    test('parses a recipe_suggestion action with recipe_id and no plan_id', () {
      final action = NextBestAction.fromJson({
        'type': 'recipe_suggestion',
        'title': 'Koche heute Omelett',
        'reason': 'Alles dafür ist da und Eier laufen heute ab.',
        'reason_facts': {
          'recipe_name': 'Omelett',
          'expiring_item_names': ['Eier'],
        },
        'action': {
          'destination': 'recipes',
          'item_ids': <dynamic>[],
          'recipe_id': 'recipe-uuid-3',
        },
      });

      expect(action, isNotNull);
      expect(action!.type, NextBestActionType.recipeSuggestion);
      expect(action.reasonFacts.recipeName, 'Omelett');
      expect(action.reasonFacts.expiringItemNames, ['Eier']);
      expect(action.action.destination, NextBestActionDestination.recipes);
      expect(action.action.recipeId, 'recipe-uuid-3');
      expect(action.action.planId, isNull); // never a MealPlanItem for a fresh suggestion
    });

    test('parses the recipes destination on its own', () {
      final action = NextBestAction.fromJson({
        'type': 'recipe_suggestion',
        'title': 'X',
        'reason': 'Y',
        'reason_facts': <String, dynamic>{},
        'action': {'destination': 'recipes', 'item_ids': <dynamic>[]},
      });

      expect(action!.action.destination, NextBestActionDestination.recipes);
    });
  });

  group('SPEC-016B: Deduction / MagicTapResult parsing', () {
    test('MagicTapResult.planId parses a real UUID string, not an int', () {
      final result = MagicTapResult.fromJson({
        'plan_id': '3ea712b7-fcef-4ab7-96bc-305515cddc16',
        'status': 'done',
        'logged_kcal': 300.0,
        'deductions': <dynamic>[],
      });

      expect(result.planId, '3ea712b7-fcef-4ab7-96bc-305515cddc16');
      expect(result.status, 'done');
    });

    test('parses real deductions with key/requested/deducted', () {
      final result = MagicTapResult.fromJson({
        'plan_id': 'plan-1',
        'status': 'done',
        'logged_kcal': 300.0,
        'deductions': [
          {'key': 'tomate', 'requested': 400.0, 'deducted': 250.0},
        ],
      });

      expect(result.deductions, hasLength(1));
      expect(result.deductions.first.key, 'tomate');
      expect(result.deductions.first.requested, 400.0);
      expect(result.deductions.first.deducted, 250.0);
    });

    test('an idempotent replay with empty deductions parses to an empty list', () {
      final result = MagicTapResult.fromJson({
        'plan_id': 'plan-1',
        'status': 'done',
        'logged_kcal': 300.0,
        'deductions': <dynamic>[],
      });

      expect(result.deductions, isEmpty);
    });
  });
}

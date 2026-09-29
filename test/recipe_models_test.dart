import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/recipes/models/recipe_models.dart';

/// POL-57 P0E/P1A — model-level tests for the additions to the Recipe
/// domain: `Recipe.dietaryTag` and the static starter-catalog shapes
/// (`StarterRecipe`/`StarterRecipeIngredient`). `RecipesRepository` is a
/// concrete class wrapping the real `ApiClient` with no fake/override
/// seam and no existing controller-level test coverage in this codebase
/// (a pre-existing gap, not introduced here) — these tests cover the pure
/// JSON-parsing contract instead.
void main() {
  group('Recipe.fromJson — dietaryTag (POL-57 P0E)', () {
    test('parses a vegan tag', () {
      final recipe = Recipe.fromJson({
        'id': 'r1', 'workspace_id': 'ws', 'name': 'Linsensuppe', 'servings': 4,
        'dietary_tag': 'vegan', 'ingredients': [],
      });
      expect(recipe.dietaryTag, 'vegan');
    });

    test('a missing dietary_tag parses as null, never a fabricated default', () {
      final recipe = Recipe.fromJson({
        'id': 'r1', 'workspace_id': 'ws', 'name': 'Linsensuppe', 'servings': 4,
        'ingredients': [],
      });
      expect(recipe.dietaryTag, isNull);
    });
  });

  group('StarterRecipe.fromJson (POL-57 P1A)', () {
    test('parses a full catalog entry with ingredients', () {
      final entry = StarterRecipe.fromJson({
        'key': 'linsensuppe',
        'name': 'Linsensuppe',
        'servings': 4,
        'dietary_tag': 'vegan',
        'default_kcal': 350.0,
        'default_protein_g': 20.0,
        'default_carbs_g': 58.0,
        'default_fat_g': 3.0,
        'ingredients': [
          {'display_name': 'Linsen', 'quantity': 300.0, 'unit': 'g'},
          {'display_name': 'Karotte', 'quantity': 2.0, 'unit': 'Stk'},
        ],
      });

      expect(entry.key, 'linsensuppe');
      expect(entry.name, 'Linsensuppe');
      expect(entry.servings, 4);
      expect(entry.dietaryTag, 'vegan');
      expect(entry.defaultKcal, 350.0);
      expect(entry.ingredients, hasLength(2));
      expect(entry.ingredients.first.displayName, 'Linsen');
      expect(entry.ingredients.first.quantity, 300.0);
      expect(entry.ingredients.first.unit, 'g');
    });

    test('an omnivore entry (no dietary_tag) parses as null, never a '
        'fabricated label', () {
      final entry = StarterRecipe.fromJson({
        'key': 'hack-reis-pfanne',
        'name': 'Hack-Reis-Pfanne',
        'servings': 4,
        'default_kcal': 560.0,
        'default_protein_g': 32.0,
        'default_carbs_g': 62.0,
        'default_fat_g': 18.0,
        'ingredients': const [],
      });
      expect(entry.dietaryTag, isNull);
      expect(entry.ingredients, isEmpty);
    });
  });
}

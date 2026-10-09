import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/recipes/models/recipe_search.dart';

import 'support/fake_recipes.dart';

/// Client-side search over the user's SAVED recipes (name + ingredients).
void main() {
  final pancakes = testRecipe(
    id: 'r1',
    name: 'Protein-Pancakes',
    ingredients: const [
      ('Skyr', 200, 'g'),
      ('Eier', 2, 'Stk'),
      ('Banane', 1, 'Stk'),
    ],
  );
  final linsen = testRecipe(
    id: 'r2',
    name: 'Linsensuppe',
    ingredients: const [('Rote Linsen', 300, 'g'), ('Karotte', 2, 'Stk')],
  );
  final bowl = testRecipe(
    id: 'r3',
    name: 'Bananen-Bowl',
    ingredients: const [('Haferflocken', 60, 'g'), ('Skyr', 250, 'g')],
  );
  final all = [pancakes, linsen, bowl];

  test('a blank query returns every recipe in its original order', () {
    expect(filterRecipes(all, ''), all);
    expect(filterRecipes(all, '   '), all);
  });

  test('matches by recipe name, case-insensitively', () {
    expect(filterRecipes(all, 'LINSENSUPPE'), [linsen]);
    expect(filterRecipes(all, 'pancake'), [pancakes]);
  });

  test('matches by ingredient display name', () {
    expect(filterRecipes(all, 'karotte'), [linsen]);
    expect(filterRecipes(all, 'haferflocken'), [bowl]);
  });

  test('an ingredient shared by several recipes returns all of them', () {
    expect(filterRecipes(all, 'skyr'), [pancakes, bowl]);
  });

  test('a match in either the name or an ingredient counts', () {
    // "Banane": an ingredient of the pancakes AND part of the bowl's name.
    expect(filterRecipes(all, 'banane'), [pancakes, bowl]);
  });

  test('every token must match (AND), across name and ingredients', () {
    expect(filterRecipes(all, 'skyr banane'), [pancakes, bowl]);
    expect(filterRecipes(all, 'skyr haferflocken'), [bowl]);
    expect(filterRecipes(all, 'skyr linsen'), isEmpty);
  });

  test('extra whitespace does not change the result', () {
    expect(filterRecipes(all, '  skyr   eier '), [pancakes]);
  });

  test('no match is an empty list, not an error', () {
    expect(filterRecipes(all, 'schokolade'), isEmpty);
  });

  test('a recipe with no ingredients is still findable by name', () {
    final bare = testRecipe(id: 'r4', name: 'Geheimrezept');
    expect(filterRecipes([bare], 'geheim'), [bare]);
    expect(filterRecipes([bare], 'skyr'), isEmpty);
  });
}

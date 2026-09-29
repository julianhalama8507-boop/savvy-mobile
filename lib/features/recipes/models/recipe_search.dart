import 'recipe_models.dart';

/// Case-insensitive client-side search over the user's SAVED recipes.
///
/// `GET /recipes/{ws}` already returns the whole (small, beta-scale)
/// workspace list, so no backend query is needed. Every whitespace-separated
/// token of [query] must match either the recipe name or at least one
/// ingredient's display name ("skyr banane" finds a recipe containing both,
/// whichever fields they appear in). A blank query returns [recipes]
/// unchanged, in their original order.
List<Recipe> filterRecipes(List<Recipe> recipes, String query) {
  final tokens =
      query
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();
  if (tokens.isEmpty) return recipes;

  bool matches(Recipe recipe, String token) {
    if (recipe.name.toLowerCase().contains(token)) return true;
    return recipe.ingredients.any(
      (i) => i.displayName.toLowerCase().contains(token),
    );
  }

  return recipes
      .where((recipe) => tokens.every((token) => matches(recipe, token)))
      .toList(growable: false);
}

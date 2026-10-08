import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/recipe_draft_models.dart';
import '../models/recipe_models.dart';

/// Repository for the SPEC-012A Recipe domain, plus the minimum meal-planning
/// write call needed to link a Recipe to a `MealPlanItem`
/// (`POST /meals/{ws}`, `savvy/domain/meals/router.py`).
class RecipesRepository {
  const RecipesRepository(this._client);

  final ApiClient _client;

  Future<List<Recipe>> fetchRecipes(String workspaceId) async {
    final json = await _client.getList('/recipes/$workspaceId');
    return json.map((r) => Recipe.fromJson(r as Map<String, dynamic>)).toList();
  }

  /// [nutrition], when provided, must carry all four values together — the
  /// backend rejects a partial snapshot (SPEC-012 correction round: no
  /// fabricated/partial nutrition, ever). [servings] is required — the
  /// explicit batch size the ingredients below yield.
  Future<Recipe> createRecipe(
    String workspaceId, {
    required String name,
    required int servings,
    required List<RecipeIngredientDraft> ingredients,
    RecipeNutritionDraft? nutrition,
  }) async {
    final json = await _client.postObject(
      '/recipes/$workspaceId',
      body: {
        'name': name,
        'servings': servings,
        'ingredients': ingredients.map((i) => i.toRequestJson()).toList(),
        if (nutrition != null) ...nutrition.toRequestJson(),
      },
    );
    return Recipe.fromJson(json);
  }

  Future<Recipe> updateRecipe(
    String workspaceId,
    String recipeId, {
    String? name,
    int? servings,
    List<RecipeIngredientDraft>? ingredients,
    RecipeNutritionDraft? nutrition,
  }) async {
    final json = await _client.patchObject(
      '/recipes/$workspaceId/$recipeId',
      body: {
        if (name != null) 'name': name,
        if (servings != null) 'servings': servings,
        if (ingredients != null)
          'ingredients': ingredients.map((i) => i.toRequestJson()).toList(),
        if (nutrition != null) ...nutrition.toRequestJson(),
      },
    );
    return Recipe.fromJson(json);
  }

  Future<void> deleteRecipe(String workspaceId, String recipeId) =>
      _client.delete('/recipes/$workspaceId/$recipeId');

  /// Discards the user's own version of a recipe (the backend keeps it as
  /// history and serves the canonical recipe again). Idempotent.
  Future<void> resetRecipeVariant(String workspaceId, String recipeId) =>
      _client.delete('/recipes/$workspaceId/$recipeId/variant');

  /// Creates a planned meal linked to [recipeId] — the minimum write path
  /// (`POST /meals/{ws}`) that makes "select/link a Recipe when planning a
  /// meal" reachable from the app.
  ///
  /// SPEC-012 serving-semantics correction: [servings] is the actual
  /// source of truth for scaling — the backend recomputes
  /// kcal/protein/carbs/fat from the recipe's per-serving snapshot *
  /// [servings] itself and OVERRIDES whatever is sent in [kcal]/[proteinG]/
  /// [carbsG]/[fatG] when the recipe has a nutrition snapshot (which this
  /// flow requires before it's reachable at all — see
  /// `recipes_screen.dart`). Those four values are still sent because the
  /// backend's generic meal-creation schema requires them for meals with
  /// no recipe too; here they only need to be a display-consistent
  /// preview, computed the same simple way the backend will (`recipe
  /// snapshot * servings`) — never a separate, divergent scaling rule.
  Future<void> planMealForRecipe(
    String workspaceId, {
    required String recipeId,
    required DateTime date,
    required String slot,
    required String name,
    required int servings,
    required double kcal,
    required double proteinG,
    required double carbsG,
    required double fatG,
  }) async {
    await _client.postObject(
      '/meals/$workspaceId',
      body: {
        'date': date.toIso8601String().split('T').first,
        'slot': slot,
        'name': name,
        'kcal': kcal,
        'protein_g': proteinG,
        'carbs_g': carbsG,
        'fat_g': fatG,
        'recipe_id': recipeId,
        'servings': servings,
      },
    );
  }

  /// POL-57 P1A/P0E: the static first-party starter catalog — read-only,
  /// never persisted until explicitly imported. [dietary] mirrors the
  /// Weekly Planner's own closed none/vegetarian/vegan vocabulary.
  Future<List<StarterRecipe>> fetchStarterCatalog(
    String workspaceId, {
    String? dietary,
  }) async {
    final json = await _client.getList(
      '/recipes/$workspaceId/starter-catalog',
      query: dietary == null ? null : {'dietary': dietary},
    );
    return json
        .map((r) => StarterRecipe.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// The whole (unfiltered) catalog as raw backend JSON, for the cache.
  Future<List<Map<String, dynamic>>> fetchStarterCatalogJson(
    String workspaceId,
  ) async {
    final json = await _client.getList('/recipes/$workspaceId/starter-catalog');
    return [for (final r in json) Map<String, dynamic>.from(r as Map)];
  }

  /// Cheap freshness probe: the revision changes exactly when the backend
  /// added, replaced or deactivated a catalog entry.
  Future<String> fetchStarterCatalogRevision(String workspaceId) async {
    final json = await _client.getObject(
      '/recipes/$workspaceId/starter-catalog/revision',
    );
    final revision = json['revision'];
    if (revision is! String || revision.isEmpty) {
      throw const FormatException('Missing "revision"');
    }
    return revision;
  }

  /// The Recipe this workspace uses for one catalog entry. Since Build 3 the
  /// backend copies nothing: it answers with the ONE global POLAWARE recipe of
  /// [catalogKey] (`is_global`), or with the workspace's own copy if it made
  /// one before Build 3. Idempotent server-side.
  Future<Recipe> importStarterRecipe(
    String workspaceId,
    String catalogKey,
  ) async {
    final json = await _client.postObject(
      '/recipes/$workspaceId/starter-catalog/$catalogKey/import',
    );
    return Recipe.fromJson(json);
  }

  /// POL-57 recipe import: sends pasted recipe TEXT to the AI Gateway's
  /// `POST /ai/{ws}/recipe-draft/extract` and returns a READ-ONLY draft.
  /// Never persists a recipe and never sends a URL to be fetched — the
  /// user reviews/edits the draft and only then does the canonical
  /// [createRecipe] save it.
  Future<RecipeDraftResult> extractRecipeDraft(
    String workspaceId,
    String text,
  ) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/recipe-draft/extract',
      body: {'text': text},
    );
    return RecipeDraftResult.fromJson(json);
  }
}

final recipesRepositoryProvider = Provider<RecipesRepository>(
  (ref) => RecipesRepository(ref.watch(apiClientProvider)),
);

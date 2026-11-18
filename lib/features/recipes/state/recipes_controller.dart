import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../shopping/state/shopping_controller.dart';
import '../../today/state/today_controller.dart';
import '../data/recipes_repository.dart';
import '../data/starter_catalog_cache.dart';
import '../models/recipe_draft_models.dart';
import '../models/recipe_models.dart';

/// Owns the workspace's recipe list — load, create, update ingredients,
/// delete, and (via [planMealForRecipe]) the write path that links a Recipe
/// to a newly planned meal.
class RecipesController extends AutoDisposeAsyncNotifier<List<Recipe>> {
  @override
  Future<List<Recipe>> build() =>
      ref.watch(recipesRepositoryProvider).fetchRecipes(
            ref.watch(activeWorkspaceIdProvider),
          );

  Future<void> refresh() async {
    state = const AsyncLoading<List<Recipe>>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  Future<Recipe> createRecipe(
    String name,
    int servings,
    List<RecipeIngredientDraft> ingredients, {
    RecipeNutritionDraft? nutrition,
  }) async {
    final created = await ref.read(recipesRepositoryProvider).createRecipe(
          ref.read(activeWorkspaceIdProvider),
          name: name,
          servings: servings,
          ingredients: ingredients,
          nutrition: nutrition,
        );
    final previous = state.valueOrNull ?? const <Recipe>[];
    state = AsyncData([...previous, created]);
    return created;
  }

  Future<Recipe> updateRecipe(
    Recipe recipe, {
    String? name,
    int? servings,
    List<RecipeIngredientDraft>? ingredients,
    RecipeNutritionDraft? nutrition,
  }) async {
    final updated = await ref.read(recipesRepositoryProvider).updateRecipe(
          ref.read(activeWorkspaceIdProvider),
          recipe.id,
          name: name,
          servings: servings,
          ingredients: ingredients,
          nutrition: nutrition,
        );
    final previous = state.valueOrNull ?? const <Recipe>[];
    state = AsyncData([
      for (final r in previous) r.id == updated.id ? updated : r,
    ]);
    return updated;
  }

  /// POL-57 P1A: resolves one catalog entry to the Recipe this workspace
  /// uses for it. Since Build 3 that is the global POLAWARE recipe itself -
  /// the backend creates no workspace copy - so it is usually already in the
  /// list; this only avoids showing it twice.
  Future<Recipe> importStarterRecipe(String catalogKey) async {
    final imported = await ref
        .read(recipesRepositoryProvider)
        .importStarterRecipe(ref.read(activeWorkspaceIdProvider), catalogKey);
    final previous = state.valueOrNull ?? const <Recipe>[];
    if (previous.any((r) => r.id == imported.id)) return imported;
    state = AsyncData([...previous, imported]);
    return imported;
  }

  /// POL-57 recipe import: runs pasted recipe [text] through the AI
  /// Gateway and returns a READ-ONLY draft. Deliberately leaves [state]
  /// untouched — nothing is persisted until the user confirms the reviewed
  /// draft via [createRecipe].
  Future<RecipeDraftResult> runRecipeDraft(String text) {
    return ref
        .read(recipesRepositoryProvider)
        .extractRecipeDraft(ref.read(activeWorkspaceIdProvider), text);
  }

  /// Build 3: discards the user's own version of [recipe], then re-reads the
  /// list - what is shown afterwards is the server's original, never a local
  /// reconstruction of it.
  Future<void> resetRecipeVariant(Recipe recipe) async {
    await ref
        .read(recipesRepositoryProvider)
        .resetRecipeVariant(ref.read(activeWorkspaceIdProvider), recipe.id);
    await refresh();
  }

  Future<void> deleteRecipe(Recipe recipe) async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(previous.where((r) => r.id != recipe.id).toList());
    }
    try {
      await ref
          .read(recipesRepositoryProvider)
          .deleteRecipe(ref.read(activeWorkspaceIdProvider), recipe.id);
    } catch (_) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  /// Plans a meal from [recipe] on [date]/[slot] for [servings] — the
  /// reachable "link a Recipe when planning a meal" flow (SPEC-012A),
  /// serving-aware (SPEC-012 correction round). [kcal]/[proteinG]/[carbsG]/
  /// [fatG] are the display-consistent preview computed by the caller
  /// (`recipe.defaultX * servings`) — the backend recomputes and is
  /// canonical regardless (see repository docstring).
  ///
  /// A planned meal changes what Today shows and what Shopping has to buy,
  /// so — like the Weekly Planner — a successful plan refreshes both instead
  /// of leaving them stale until the next manual pull-to-refresh.
  Future<void> planMealForRecipe(
    Recipe recipe, {
    required DateTime date,
    required String slot,
    required int servings,
    required double kcal,
    required double proteinG,
    required double carbsG,
    required double fatG,
  }) async {
    await ref.read(recipesRepositoryProvider).planMealForRecipe(
          ref.read(activeWorkspaceIdProvider),
          recipeId: recipe.id,
          date: date,
          slot: slot,
          name: recipe.name,
          servings: servings,
          kcal: kcal,
          proteinG: proteinG,
          carbsG: carbsG,
          fatG: fatG,
        );
    await Future.wait<void>([
      ref.read(todayControllerProvider.notifier).refresh(),
      // Legacy list: only when something is actually showing it (see
      // `syncAllDomains`); creating it just to refresh it costs four GETs.
      if (ref.exists(shoppingControllerProvider))
        ref.read(shoppingControllerProvider.notifier).refresh(),
    ]);
  }
}

final recipesControllerProvider =
    AsyncNotifierProvider.autoDispose<RecipesController, List<Recipe>>(
        RecipesController.new);

/// The first-party starter catalog, loaded on demand (used by the protein-gap
/// resolution). Read-only — nothing is imported by loading it.
final starterCatalogProvider =
    FutureProvider.autoDispose<List<StarterRecipe>>((ref) {
  // Cached on device, but only while the backend's catalog revision says the
  // cache is current: newly imported recipes appear without an app update.
  return ref
      .watch(starterCatalogLoaderProvider)
      .load(ref.watch(activeWorkspaceIdProvider));
});

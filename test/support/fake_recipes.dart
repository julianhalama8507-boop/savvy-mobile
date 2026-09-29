import 'dart:async';

import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/models/recipe_draft_models.dart';
import 'package:savvy/features/recipes/models/recipe_models.dart';

/// A saved [Recipe] for tests. Ingredients are `(name, quantity, unit)`.
/// Nutrition (per serving) is all-or-nothing, like the real contract.
Recipe testRecipe({
  required String id,
  required String name,
  List<(String, double, String)> ingredients = const [],
  int servings = 2,
  double? kcal,
  double? protein,
  double carbs = 40,
  double fat = 10,
  String? dietaryTag,
}) =>
    Recipe(
      id: id,
      workspaceId: 'ws-recipes-test',
      name: name,
      servings: servings,
      defaultKcal: kcal,
      defaultProteinG: kcal == null ? null : protein,
      defaultCarbsG: kcal == null ? null : carbs,
      defaultFatG: kcal == null ? null : fat,
      dietaryTag: dietaryTag,
      ownerId: 1,
      ownerName: 'Test',
      visibilityTag: 'household',
      ingredients: [
        for (var i = 0; i < ingredients.length; i++)
          RecipeIngredient(
            id: i + 1,
            productKey: ingredients[i].$1.toLowerCase(),
            displayName: ingredients[i].$1,
            quantity: ingredients[i].$2,
            unit: ingredients[i].$3,
          ),
      ],
    );

StarterRecipe testStarter({
  required String key,
  required String name,
  String? dietaryTag,
  double kcal = 400,
  double protein = 30,
  List<(String, double, String)> ingredients = const [('Skyr', 250, 'g')],
}) =>
    StarterRecipe(
      key: key,
      name: name,
      servings: 2,
      dietaryTag: dietaryTag,
      defaultKcal: kcal,
      defaultProteinG: protein,
      defaultCarbsG: 40,
      defaultFatG: 8,
      ingredients: [
        for (final i in ingredients)
          StarterRecipeIngredient(
              displayName: i.$1, quantity: i.$2, unit: i.$3),
      ],
    );

/// In-memory [RecipesRepository]. Records every call so tests can prove
/// what was (and was not) persisted.
class FakeRecipesRepository implements RecipesRepository {
  FakeRecipesRepository({List<Recipe>? recipes, List<StarterRecipe>? catalog})
      : recipes = [...?recipes],
        catalog = [...?catalog];

  final List<Recipe> recipes;
  final List<StarterRecipe> catalog;

  // extractRecipeDraft
  RecipeDraftResult? nextDraft;
  Object? failDraftWith;
  Completer<void>? draftGate;
  final List<String> draftTexts = [];

  // createRecipe
  Object? failCreateWith;
  final List<Map<String, dynamic>> createCalls = [];

  // starter catalog
  final List<String?> catalogRequests = [];
  final List<String> importedKeys = [];

  final List<Map<String, dynamic>> plannedMeals = [];

  @override
  Future<List<Recipe>> fetchRecipes(String workspaceId) async =>
      List.unmodifiable(recipes);

  @override
  Future<Recipe> createRecipe(
    String workspaceId, {
    required String name,
    required int servings,
    required List<RecipeIngredientDraft> ingredients,
    RecipeNutritionDraft? nutrition,
  }) async {
    createCalls.add({
      'workspaceId': workspaceId,
      'name': name,
      'servings': servings,
      'ingredients': [for (final i in ingredients) i.toRequestJson()],
      'nutrition': nutrition?.toRequestJson(),
    });
    final failure = failCreateWith;
    if (failure != null) throw failure;
    final created = testRecipe(
      id: 'created-${createCalls.length}',
      name: name,
      servings: servings,
      ingredients: [for (final i in ingredients) (i.displayName, i.quantity, i.unit)],
      kcal: nutrition?.kcal,
      protein: nutrition?.proteinG,
      carbs: nutrition?.carbsG ?? 0,
      fat: nutrition?.fatG ?? 0,
    );
    recipes.add(created);
    return created;
  }

  @override
  Future<RecipeDraftResult> extractRecipeDraft(
    String workspaceId,
    String text,
  ) async {
    draftTexts.add(text);
    await draftGate?.future;
    final failure = failDraftWith;
    if (failure != null) throw failure;
    return nextDraft ??
        const RecipeDraftResult(
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-draft',
        );
  }

  @override
  Future<List<StarterRecipe>> fetchStarterCatalog(
    String workspaceId, {
    String? dietary,
  }) async {
    catalogRequests.add(dietary);
    return [
      for (final e in catalog)
        if (dietary == null || e.dietaryTag == dietary) e,
    ];
  }

  @override
  Future<Recipe> importStarterRecipe(String workspaceId, String catalogKey) async {
    importedKeys.add(catalogKey);
    final entry = catalog.firstWhere((e) => e.key == catalogKey);
    final imported = testRecipe(
      id: 'starter-$catalogKey',
      name: entry.name,
      servings: entry.servings,
      ingredients: [
        for (final i in entry.ingredients) (i.displayName, i.quantity, i.unit)
      ],
      kcal: entry.defaultKcal,
      protein: entry.defaultProteinG,
    );
    recipes.add(imported);
    return imported;
  }

  @override
  Future<Recipe> updateRecipe(
    String workspaceId,
    String recipeId, {
    String? name,
    int? servings,
    List<RecipeIngredientDraft>? ingredients,
    RecipeNutritionDraft? nutrition,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> deleteRecipe(String workspaceId, String recipeId) async =>
      throw UnimplementedError();

  @override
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
    plannedMeals.add({'recipeId': recipeId, 'slot': slot, 'servings': servings});
  }
}

/// Dart models mirroring the backend's SPEC-012A Recipe domain
/// (`savvy/domain/recipes/schemas.py`).
///
/// Backend contract:
///  * `GET    /recipes/{ws}`               -> `List<Recipe>`
///  * `POST   /recipes/{ws}`               <- `RecipeCreate` -> `Recipe`
///  * `GET    /recipes/{ws}/{id}`          -> `Recipe`
///  * `PATCH  /recipes/{ws}/{id}`          <- partial -> `Recipe`
///  * `DELETE /recipes/{ws}/{id}`
///  * `DELETE /recipes/{ws}/{id}/variant`  -> `Recipe` (the canonical recipe again)
///
/// Build 3: the list also contains every published GLOBAL POLAWARE recipe
/// ([Recipe.isGlobal]) - no import step. A global recipe is read-only; editing
/// it stores the user's own private version on the server
/// ([Recipe.isUserVariant]) and never changes the recipe for anyone else.
///
/// `product_key` is always server-derived — the client never sends one (see
/// [RecipeIngredientDraft.toRequestJson], which only ever carries
/// `display_name` / `quantity` / `unit`).
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// One resolved ingredient requirement, as returned by the backend.
class RecipeIngredient {
  const RecipeIngredient({
    required this.id,
    required this.productKey,
    required this.displayName,
    required this.quantity,
    required this.unit,
    this.ingredientKind,
    this.showQuantity = true,
  });

  final int id;
  final String productKey;
  final String displayName;
  final double quantity;
  final String unit;

  /// `food` | `pantry` | `spice` | `untracked`; `null` = not classified.
  final String? ingredientKind;

  /// `false` ONLY for an authored spice: it is listed by name, never with an
  /// amount ("Pfeffer", not "Pfeffer 3 ml"). Decided by the backend, never
  /// guessed from the name here. [quantity] is still the true amount (the
  /// editor needs it).
  final bool showQuantity;

  factory RecipeIngredient.fromJson(Map<String, dynamic> json) =>
      RecipeIngredient(
        id: json['id'] as int? ?? 0,
        productKey: json['product_key'] as String? ?? '',
        displayName: json['display_name'] as String? ?? '',
        quantity: _asDouble(json['quantity']),
        unit: json['unit'] as String? ?? '',
        ingredientKind: json['ingredient_kind'] as String?,
        showQuantity: json['show_quantity'] as bool? ?? true,
      );
}

/// A client-side draft ingredient row while composing/editing a recipe —
/// deliberately has no `product_key`: the server always derives it.
class RecipeIngredientDraft {
  const RecipeIngredientDraft({
    required this.displayName,
    required this.quantity,
    required this.unit,
  });

  final String displayName;
  final double quantity;
  final String unit;

  Map<String, dynamic> toRequestJson() => {
        'display_name': displayName,
        'quantity': quantity,
        'unit': unit,
      };
}

/// All four values together, or none — mirrors the backend's all-or-nothing
/// validation for [RecipeCreate]/[RecipeUpdate]'s nutrition snapshot.
class RecipeNutritionDraft {
  const RecipeNutritionDraft({
    required this.kcal,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
  });

  final double kcal;
  final double proteinG;
  final double carbsG;
  final double fatG;

  Map<String, dynamic> toRequestJson() => {
        'default_kcal': kcal,
        'default_protein_g': proteinG,
        'default_carbs_g': carbsG,
        'default_fat_g': fatG,
      };
}

class Recipe {
  const Recipe({
    required this.id,
    required this.workspaceId,
    required this.name,
    required this.servings,
    this.defaultKcal,
    this.defaultProteinG,
    this.defaultCarbsG,
    this.defaultFatG,
    this.dietaryTag,
    required this.ownerId,
    required this.ownerName,
    required this.visibilityTag,
    required this.ingredients,
    this.isGlobal = false,
    this.catalogKey,
    this.isUserVariant = false,
    this.variantRevision,
  });

  final String id;
  final String workspaceId;
  final String name;

  /// A published POLAWARE recipe every user sees. It cannot be deleted and an
  /// edit never changes it - an edit becomes the user's own version.
  final bool isGlobal;

  /// Stable catalog identity of a global recipe.
  final String? catalogKey;

  /// What is shown is the user's OWN version of this recipe (stored on the
  /// server, private to them). It can be reset to the original.
  final bool isUserVariant;
  final int? variantRevision;

  /// A recipe of this workspace that can be deleted.
  bool get canDelete => !isGlobal;

  /// SPEC-012 serving-semantics correction — the explicit, required
  /// canonical basis:
  ///  * [servings] — how many servings this recipe's ingredient list yields.
  ///  * [RecipeIngredient.quantity] — for the FULL BATCH (unchanged).
  ///  * [defaultKcal] etc. — PER SERVING.
  final int servings;

  /// An OPTIONAL, all-or-nothing nutrition snapshot (PER SERVING — see
  /// [servings]) entered once by whoever created/edited the recipe — never
  /// invented by this app. Null means "not entered yet"; [hasNutrition]
  /// is the single place that decides whether planning a meal from this
  /// recipe is currently possible without asking the user to guess.
  final double? defaultKcal;
  final double? defaultProteinG;
  final double? defaultCarbsG;
  final double? defaultFatG;

  /// POL-57 P0E — `'vegetarian'` | `'vegan'` | null ("not classified",
  /// never inferred/guessed). Drives the Weekly Planner's dietary
  /// hard-filter (see `weekly_planner_sheet.dart`).
  final String? dietaryTag;

  final int? ownerId;
  final String? ownerName;
  final String visibilityTag;
  final List<RecipeIngredient> ingredients;

  bool get hasNutrition =>
      defaultKcal != null &&
      defaultProteinG != null &&
      defaultCarbsG != null &&
      defaultFatG != null;

  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(
        id: json['id'] as String? ?? '',
        workspaceId: json['workspace_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        servings: _asInt(json['servings']),
        defaultKcal:
            json['default_kcal'] == null ? null : _asDouble(json['default_kcal']),
        defaultProteinG: json['default_protein_g'] == null
            ? null
            : _asDouble(json['default_protein_g']),
        defaultCarbsG: json['default_carbs_g'] == null
            ? null
            : _asDouble(json['default_carbs_g']),
        defaultFatG:
            json['default_fat_g'] == null ? null : _asDouble(json['default_fat_g']),
        dietaryTag: json['dietary_tag'] as String?,
        ownerId: json['owner_id'] as int?,
        ownerName: json['owner_name'] as String?,
        visibilityTag: json['visibility_tag'] as String? ?? 'household',
        ingredients: (json['ingredients'] as List<dynamic>? ?? const [])
            .map((i) => RecipeIngredient.fromJson(i as Map<String, dynamic>))
            .toList(),
        isGlobal: json['is_global'] as bool? ?? false,
        catalogKey: json['catalog_key'] as String?,
        isUserVariant: json['is_user_variant'] as bool? ?? false,
        variantRevision: json['variant_revision'] as int?,
      );
}

/// One entry of the static, first-party starter recipe catalog (POL-57
/// P1A/P0E) — mirrors `StarterRecipeOut`. Never a persisted `Recipe` until
/// explicitly imported via `RecipesRepository.importStarterRecipe`.
class StarterRecipeIngredient {
  const StarterRecipeIngredient({
    required this.displayName,
    required this.quantity,
    required this.unit,
  });

  final String displayName;
  final double quantity;
  final String unit;

  factory StarterRecipeIngredient.fromJson(Map<String, dynamic> json) =>
      StarterRecipeIngredient(
        displayName: json['display_name'] as String? ?? '',
        quantity: _asDouble(json['quantity']),
        unit: json['unit'] as String? ?? '',
      );
}

class StarterRecipe {
  const StarterRecipe({
    required this.key,
    required this.name,
    required this.servings,
    this.dietaryTag,
    required this.defaultKcal,
    required this.defaultProteinG,
    required this.defaultCarbsG,
    required this.defaultFatG,
    required this.ingredients,
  });

  final String key;
  final String name;
  final int servings;
  final String? dietaryTag;
  final double defaultKcal;
  final double defaultProteinG;
  final double defaultCarbsG;
  final double defaultFatG;
  final List<StarterRecipeIngredient> ingredients;

  factory StarterRecipe.fromJson(Map<String, dynamic> json) => StarterRecipe(
        key: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
        servings: _asInt(json['servings']),
        dietaryTag: json['dietary_tag'] as String?,
        defaultKcal: _asDouble(json['default_kcal']),
        defaultProteinG: _asDouble(json['default_protein_g']),
        defaultCarbsG: _asDouble(json['default_carbs_g']),
        defaultFatG: _asDouble(json['default_fat_g']),
        ingredients: (json['ingredients'] as List<dynamic>? ?? const [])
            .map((i) =>
                StarterRecipeIngredient.fromJson(i as Map<String, dynamic>))
            .toList(),
      );
}

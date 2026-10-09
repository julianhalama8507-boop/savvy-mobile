/// Dart model for `POST /ai/{workspace_id}/recipe-draft/extract`
/// (`savvy/domain/ai/schemas.py::RecipeDraftOut`, POL-57 recipe import).
///
/// A READ-ONLY draft. Nothing here is a persisted `Recipe`: the import
/// sheet shows every field as an editable "KI-Entwurf – bitte prüfen" and
/// only the existing canonical `POST /recipes/{ws}` (via
/// `RecipesController.createRecipe`) saves it after explicit confirmation.
library;

/// One ingredient row of a draft. [quantity] and [unit] are `null` when the
/// pasted text did not state them — never defaulted. The canonical Recipe
/// contract requires both, so the review step makes the user resolve every
/// `null` before saving.
class RecipeDraftIngredient {
  const RecipeDraftIngredient({
    required this.displayName,
    this.quantity,
    this.unit,
  });

  final String displayName;
  final double? quantity;
  final String? unit;

  factory RecipeDraftIngredient.fromJson(Map<String, dynamic> json) {
    final name = json['display_name'];
    if (name is! String) {
      throw const FormatException(
        'RecipeDraftIngredient: display_name was missing or not a string.',
      );
    }
    return RecipeDraftIngredient(
      displayName: name,
      quantity: (json['quantity'] as num?)?.toDouble(),
      unit: json['unit'] as String?,
    );
  }
}

class RecipeDraftResult {
  const RecipeDraftResult({
    this.name,
    this.servings,
    this.ingredients = const [],
    this.kcal,
    this.proteinG,
    this.carbsG,
    this.fatG,
    required this.status,
    required this.provider,
    required this.degraded,
    required this.requestId,
    this.errorCode,
    this.model,
  });

  final String? name;

  /// `null` when the text did not state a serving count — the user must
  /// enter one; the app never guesses.
  final int? servings;
  final List<RecipeDraftIngredient> ingredients;

  /// PER SERVING, all-or-nothing, and only set when the pasted text itself
  /// stated them (the backend never estimates).
  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  /// `'ok'` | `'unavailable'`.
  final String status;
  final String provider;
  final bool degraded;
  final String? errorCode;
  final String? model;
  final String requestId;

  bool get isUnavailable => status == 'unavailable';

  /// A real, reviewable draft exists — as opposed to "unavailable" or a
  /// genuine "no recipe found in this text" `'ok'` response (both leave
  /// [ingredients] empty).
  bool get hasDraft => status == 'ok' && ingredients.isNotEmpty;

  bool get hasNutrition =>
      kcal != null && proteinG != null && carbsG != null && fatG != null;

  /// `status`/`provider`/`degraded`/`request_id` are required by the real
  /// backend contract — a 200 response missing one is malformed and this
  /// throws rather than substituting a fabricated "ok" state.
  factory RecipeDraftResult.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final provider = json['provider'];
    final degraded = json['degraded'];
    final requestId = json['request_id'];
    if (status is! String ||
        provider is! String ||
        degraded is! bool ||
        requestId is! String) {
      throw const FormatException(
        'RecipeDraftResult: malformed extraction response — a required '
        'field was missing or had the wrong type.',
      );
    }
    return RecipeDraftResult(
      name: json['name'] as String?,
      servings: (json['servings'] as num?)?.toInt(),
      ingredients: (json['ingredients'] as List<dynamic>? ?? const [])
          .map((i) => RecipeDraftIngredient.fromJson(i as Map<String, dynamic>))
          .toList(growable: false),
      kcal: (json['kcal'] as num?)?.toDouble(),
      proteinG: (json['protein_g'] as num?)?.toDouble(),
      carbsG: (json['carbs_g'] as num?)?.toDouble(),
      fatG: (json['fat_g'] as num?)?.toDouble(),
      status: status,
      provider: provider,
      degraded: degraded,
      errorCode: json['error_code'] as String?,
      model: json['model'] as String?,
      requestId: requestId,
    );
  }
}

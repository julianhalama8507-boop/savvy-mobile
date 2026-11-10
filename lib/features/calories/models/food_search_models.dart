/// Dart models for SPEC-015C's catalog food-search/log contract.
///
///  * `GET  /products/{workspace_id}/search?query=...`   -> [FoodSearchResult]
///  * `GET  /products/{workspace_id}/foods/usda/{fdc_id}` -> [FoodDetail]
///  * `POST /nutrition/{workspace_id}/logs/from-food`      <- [LogFromFoodRequest]
///
/// Mirrors `savvy/domain/products/schemas.py` (`FoodSearchResultOut`,
/// `FoodDetailOut`) and `savvy/domain/nutrition/schemas.py`
/// (`NutritionLogFromFoodCreate`) field for field.
///
/// HARD SOURCE-OF-TRUTH RULE: [LogFromFoodRequest] deliberately carries no
/// kcal/protein/carbs/fat field — the backend re-resolves
/// `provider`+`externalId` itself and computes the persisted nutrition
/// server-side (see `savvy/domain/nutrition/router.py::create_nutrition_log_from_food`).
/// Any kcal/macro figure shown in this app for a catalog-based food is a
/// non-authoritative, display-only preview computed from [FoodSearchResult]/
/// [FoodDetail] — never sent back to the backend.
library;

double? _asDoubleOrNull(dynamic v) => v == null ? null : (v as num).toDouble();

/// One ranked, provider-neutral search hit. Currently always `provider ==
/// 'usda'` — `GET /products/{workspace_id}/search` is USDA-only (barcode
/// stays on the existing `/lookup` endpoint).
class FoodSearchResult {
  const FoodSearchResult({
    required this.provider,
    required this.externalId,
    required this.name,
    this.brand,
    this.dataType,
    required this.nutritionBasis,
    this.kcal,
    this.proteinG,
    this.carbsG,
    this.fatG,
    required this.dataComplete,
  });

  final String provider;
  final String externalId;
  final String name;
  final String? brand;
  final String? dataType;
  final String nutritionBasis;
  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;
  final bool dataComplete;

  /// Whether this result can be selected and logged at all. A search
  /// result missing macros, or without a per-100g basis, is shown but
  /// disabled — never silently treated as loggable with zero-filled
  /// nutrition (see the approved architecture's "no fake nutrients" rule).
  bool get isLoggable => dataComplete && nutritionBasis == 'per_100g';

  factory FoodSearchResult.fromJson(Map<String, dynamic> json) => FoodSearchResult(
        provider: json['provider'] as String? ?? 'usda',
        externalId: json['external_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        brand: json['brand'] as String?,
        dataType: json['data_type'] as String?,
        nutritionBasis: json['nutrition_basis'] as String? ?? 'unavailable',
        kcal: _asDoubleOrNull(json['kcal']),
        proteinG: _asDoubleOrNull(json['protein_g']),
        carbsG: _asDoubleOrNull(json['carbs_g']),
        fatG: _asDoubleOrNull(json['fat_g']),
        dataComplete: json['data_complete'] as bool? ?? false,
      );
}

/// Authoritative-at-fetch-time detail for one selected food. "Authoritative"
/// here only describes the preview shown before submit — the actual
/// persisted values are always (re-)computed by the backend at submit time
/// from a fresh resolution, per the hard source-of-truth rule.
class FoodDetail {
  const FoodDetail({
    required this.provider,
    required this.externalId,
    required this.name,
    this.brand,
    this.barcode,
    required this.nutritionBasis,
    this.kcal,
    this.proteinG,
    this.carbsG,
    this.fatG,
    this.servingSizeG,
    required this.dataComplete,
  });

  final String provider;
  final String externalId;
  final String name;
  final String? brand;
  final String? barcode;
  final String nutritionBasis;
  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;
  final double? servingSizeG;
  final bool dataComplete;

  bool get isLoggable => dataComplete && nutritionBasis == 'per_100g';

  factory FoodDetail.fromJson(Map<String, dynamic> json) => FoodDetail(
        provider: json['provider'] as String? ?? 'usda',
        externalId: json['external_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        brand: json['brand'] as String?,
        barcode: json['barcode'] as String?,
        nutritionBasis: json['nutrition_basis'] as String? ?? 'unavailable',
        kcal: _asDoubleOrNull(json['kcal']),
        proteinG: _asDoubleOrNull(json['protein_g']),
        carbsG: _asDoubleOrNull(json['carbs_g']),
        fatG: _asDoubleOrNull(json['fat_g']),
        servingSizeG: _asDoubleOrNull(json['serving_size_g']),
        dataComplete: json['data_complete'] as bool? ?? false,
      );
}

/// The outgoing payload for `POST /nutrition/{workspace_id}/logs/from-food`.
/// Deliberately carries no kcal/macro field — see this file's header.
class LogFromFoodRequest {
  const LogFromFoodRequest({
    required this.provider,
    required this.externalId,
    required this.quantityValue,
    this.quantityUnit = 'g',
    this.clientKey,
  });

  final String provider;
  final String externalId;
  final double quantityValue;
  final String quantityUnit;

  /// FPD-01 C: idempotency key of THIS confirmation. Sent again on a retry of
  /// the same confirmation, so a double tap or a lost response is one entry.
  final String? clientKey;

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'external_id': externalId,
        'quantity': {'value': quantityValue, 'unit': quantityUnit},
        if (clientKey != null) 'client_key': clientKey,
      };
}

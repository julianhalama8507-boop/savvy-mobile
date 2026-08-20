/// Dart models for the live product-lookup backend contract.
///
///  * `GET /products/{workspace_id}/lookup?barcode=...` -> [ProductLookupResult]
///
/// This is the *only* door to third-party product data — the client never
/// calls a barcode/food database directly (no API key ships in the app).
///
/// Mirrors `savvy/domain/products/schemas.py::ProductLookupOut` field for
/// field, verified against the live backend source (`domain/products/`),
/// not the old, unmounted `savvy/api/v1/routers/integrations.py`.
library;

double? _asDoubleOrNull(dynamic v) => v == null ? null : (v as num).toDouble();

/// How [ProductLookupResult.kcal]/[ProductLookupResult.proteinG]/
/// [ProductLookupResult.carbsG]/[ProductLookupResult.fatG] should be scaled
/// to a "grams eaten" amount. Mirrors the backend's `NutritionBasis` enum
/// (`domain/products/models.py`) exactly — this is deliberately explicit
/// rather than assumed, because the concrete provider behind the endpoint
/// could change what basis it reports.
enum NutritionBasis {
  /// Figures are per 100g. The only basis the live OpenFoodFacts provider
  /// actually returns today, but not the only one the schema allows.
  per100g,

  /// Figures are per one serving; [ProductLookupResult.servingSizeG] says
  /// how many grams that serving is.
  perServing,

  /// Figures are per package; [ProductLookupResult.servingSizeG] says how
  /// many grams the package is.
  perPackage,

  /// Anything the client doesn't recognize. Deliberately not defaulted to
  /// [per100g] — an unrecognized basis means the figures cannot be scaled
  /// safely, so callers must treat this the same as "no usable nutrition
  /// data" rather than silently guessing the basis.
  unknown;

  static NutritionBasis fromWire(String? value) => switch (value) {
        'per_100g' => NutritionBasis.per100g,
        'per_serving' => NutritionBasis.perServing,
        'per_package' => NutritionBasis.perPackage,
        _ => NutritionBasis.unknown,
      };
}

/// Mirrors `ProductLookupOut`.
///
/// Unlike the old, dead `/integrations/.../product-lookup` endpoint this
/// replaces, the live backend *does* return macros (`protein_g`/`carbs_g`/
/// `fat_g`) alongside calories — see [proteinG]/[carbsG]/[fatG] below.
class ProductLookupResult {
  const ProductLookupResult({
    required this.found,
    required this.barcode,
    this.productName,
    this.brand,
    this.nutritionBasis = NutritionBasis.unknown,
    this.kcal,
    this.proteinG,
    this.carbsG,
    this.fatG,
    this.servingSizeG,
    this.source,
    this.packageQuantity,
    this.packageUnit,
  });

  final bool found;
  final String barcode;
  final String? productName;
  final String? brand;

  /// The basis [kcal]/[proteinG]/[carbsG]/[fatG] are reported on. See
  /// [NutritionBasis] for how to scale them to a "grams eaten" amount.
  final NutritionBasis nutritionBasis;
  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  /// Grams [kcal]/etc. apply to when [nutritionBasis] is not per-100g.
  /// Null when the basis is per-100g (needs no extra context) or when the
  /// backend didn't provide one for a non-per-100g basis — in the latter
  /// case the figures cannot be scaled and must not be prefilled.
  final double? servingSizeG;
  final String? source;

  /// SPEC-013C: a deterministically-parsed package/net quantity for this
  /// concrete barcode product (e.g. 500g) — a SUGGESTION only. Null
  /// whenever the provider's raw quantity string was missing or ambiguous
  /// (never guessed). Confirming this into reusable Shopping procurement
  /// knowledge requires an explicit user action against the
  /// procurement-profiles endpoint — it is never applied automatically.
  final double? packageQuantity;
  final String? packageUnit;

  factory ProductLookupResult.fromJson(Map<String, dynamic> json) =>
      ProductLookupResult(
        found: json['found'] as bool? ?? false,
        barcode: json['barcode'] as String? ?? '',
        productName: json['product_name'] as String?,
        brand: json['brand'] as String?,
        nutritionBasis: NutritionBasis.fromWire(json['nutrition_basis'] as String?),
        kcal: _asDoubleOrNull(json['kcal']),
        proteinG: _asDoubleOrNull(json['protein_g']),
        carbsG: _asDoubleOrNull(json['carbs_g']),
        fatG: _asDoubleOrNull(json['fat_g']),
        servingSizeG: _asDoubleOrNull(json['serving_size_g']),
        source: json['source'] as String?,
        packageQuantity: _asDoubleOrNull(json['package_quantity']),
        packageUnit: json['package_unit'] as String?,
      );

  /// The gram amount [kcal]/[proteinG]/[carbsG]/[fatG] are reported for,
  /// or null when that amount cannot be determined safely (unknown basis,
  /// or a non-per-100g basis with no [servingSizeG] given). Callers must
  /// treat null as "do not prefill" rather than guessing 100g.
  double? get reportedBasisGrams => switch (nutritionBasis) {
        NutritionBasis.per100g => 100,
        NutritionBasis.perServing || NutritionBasis.perPackage => servingSizeG,
        NutritionBasis.unknown => null,
      };
}

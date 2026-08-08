/// Dart models for `savvy/api/v1/routers/integrations.py`:
///
///  * `GET /integrations/{workspace_id}/config`          -> [IntegrationFlags]
///  * `GET /integrations/{workspace_id}/product-lookup`  -> [ProductLookupResult]
///
/// This is the *only* door to third-party product data — the client never
/// calls a barcode/food database directly (no API key ships in the app).
library;

double? _asDoubleOrNull(dynamic v) => v == null ? null : (v as num).toDouble();

/// Mirrors `IntegrationFlagsOut` — booleans only, never credentials.
class IntegrationFlags {
  const IntegrationFlags({required this.foodLookupEnabled});

  final bool foodLookupEnabled;

  factory IntegrationFlags.fromJson(Map<String, dynamic> json) =>
      IntegrationFlags(
        foodLookupEnabled: json['food_lookup_enabled'] as bool? ?? false,
      );
}

/// Mirrors `ProductLookupOut`.
///
/// Note what this deliberately does **not** carry: `carbs_g`/`protein_g`/
/// `fat_g`. The backend's OpenFoodFacts lookup only ever resolves calories
/// (`kcalPer100`) — macros are never returned, so a scan-confirmed log can
/// prefill calories but must always leave macros as an optional, honestly
/// blank field for the person to fill in themselves (see
/// `ScanLogSheet` — Phase 2 never fabricates a macro value here).
///
/// `amount` is the *package* quantity OpenFoodFacts reports (defaults to
/// `1.0` when upstream is silent) — not a serving size. The confirmation UI
/// must expose its own editable "grams eaten" field rather than trusting it
/// as-is.
class ProductLookupResult {
  const ProductLookupResult({
    required this.found,
    required this.barcode,
    required this.source,
    this.itemName,
    this.category,
    this.icon,
    this.unit,
    this.amount,
    this.pricePerUnit,
    this.kcalPer100,
  });

  final bool found;
  final String barcode;
  final String source;
  final String? itemName;
  final String? category;
  final String? icon;
  final String? unit;
  final double? amount;
  final double? pricePerUnit;
  final double? kcalPer100;

  factory ProductLookupResult.fromJson(Map<String, dynamic> json) =>
      ProductLookupResult(
        found: json['found'] as bool? ?? false,
        barcode: json['barcode'] as String? ?? '',
        source: json['source'] as String? ?? 'openfoodfacts',
        itemName: json['item_name'] as String?,
        category: json['category'] as String?,
        icon: json['icon'] as String?,
        unit: json['unit'] as String?,
        amount: _asDoubleOrNull(json['amount']),
        pricePerUnit: _asDoubleOrNull(json['price_per_unit']),
        kcalPer100: _asDoubleOrNull(json['kcal_per_100']),
      );
}

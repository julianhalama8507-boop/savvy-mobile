/// Dart models for the SPEC-011B Phase 1 calories router
/// (`savvy/api/v1/routers/calories.py`):
///
///  * `POST   /calories/{workspace_id}/log`           <- [FoodLogRequest.toJson]
///  * `GET    /calories/{workspace_id}/logs`           -> List<[CalorieLogEntry]>
///  * `DELETE /calories/{workspace_id}/logs/{log_id}`
///  * `GET    /calories/{workspace_id}/recent`         -> List<[RecentLoggableProduct]>
///
/// This feature intentionally owns none of the *daily aggregate* — that is
/// `MacroSummary` in `features/today/models/today_models.dart`, read from the
/// canonical `GET /today/{workspace_id}`. These models only ever describe
/// individual log rows ("what did I log"), never a computed total.
library;

double? _asDoubleOrNull(dynamic v) => v == null ? null : (v as num).toDouble();

/// Mirrors `CalorieLogOut`. `id` is a plain SQL integer primary key on
/// `calorie_logs` (no UUID column on this table — see SPEC-011B Phase 1
/// notes), so this stays `int`, unlike ids on rows already migrated to
/// UUIDs elsewhere in the app.
class CalorieLogEntry {
  const CalorieLogEntry({
    required this.id,
    required this.itemName,
    required this.calories,
    required this.date,
    required this.source,
    this.grams,
    this.carbsG,
    this.proteinG,
    this.fatG,
  });

  final int id;
  final String itemName;
  final double calories;
  final DateTime date;
  final String source;
  final double? grams;
  final double? carbsG;
  final double? proteinG;
  final double? fatG;

  /// True when the backend has real macro numbers for this entry (manual
  /// entries may omit them — this client never fabricates a substitute).
  bool get hasMacros => carbsG != null || proteinG != null || fatG != null;

  factory CalorieLogEntry.fromJson(Map<String, dynamic> json) => CalorieLogEntry(
        id: json['id'] as int,
        itemName: json['item_name'] as String? ?? '',
        calories: (json['calories'] as num?)?.toDouble() ?? 0,
        date: DateTime.parse(json['date'] as String),
        source: json['source'] as String? ?? 'manual',
        grams: _asDoubleOrNull(json['grams']),
        carbsG: _asDoubleOrNull(json['carbs_g']),
        proteinG: _asDoubleOrNull(json['protein_g']),
        fatG: _asDoubleOrNull(json['fat_g']),
      );
}

/// Mirrors `RecentLoggableProductOut` — a re-loggable *product*, not an
/// individual log row (no `id`/`date`). Fetched now so the scan/1-tap-relog
/// flow (a later phase) has a repository method ready; not yet rendered by
/// any Phase 1 UI.
class RecentLoggableProduct {
  const RecentLoggableProduct({
    required this.name,
    required this.calories,
    required this.source,
    this.grams,
    this.kcalPer100,
    this.carbsG,
    this.proteinG,
    this.fatG,
  });

  final String name;
  final double calories;
  final String source;
  final double? grams;
  final double? kcalPer100;
  final double? carbsG;
  final double? proteinG;
  final double? fatG;

  factory RecentLoggableProduct.fromJson(Map<String, dynamic> json) =>
      RecentLoggableProduct(
        name: json['name'] as String? ?? '',
        calories: (json['calories'] as num?)?.toDouble() ?? 0,
        source: json['source'] as String? ?? 'manual',
        grams: _asDoubleOrNull(json['grams']),
        kcalPer100: _asDoubleOrNull(json['kcal_per_100']),
        carbsG: _asDoubleOrNull(json['carbs_g']),
        proteinG: _asDoubleOrNull(json['protein_g']),
        fatG: _asDoubleOrNull(json['fat_g']),
      );
}

/// The outgoing payload for a manual log entry — mirrors `FoodLogCreate`.
///
/// Every nutrition field here is exactly what the user typed. Nothing is
/// derived or estimated client-side: if they leave macros blank, `null` is
/// sent, and the backend stores `NULL` rather than a guessed value.
class FoodLogRequest {
  const FoodLogRequest({
    required this.name,
    required this.kcal,
    this.grams,
    this.kcalPer100,
    this.source = 'manual',
    this.carbsG,
    this.proteinG,
    this.fatG,
  });

  final String name;
  final double kcal;
  final double? grams;
  final double? kcalPer100;
  final String source;
  final double? carbsG;
  final double? proteinG;
  final double? fatG;

  Map<String, dynamic> toJson() => {
        'name': name,
        'kcal': kcal,
        if (grams != null) 'grams': grams,
        if (kcalPer100 != null) 'kcal_per_100': kcalPer100,
        'source': source,
        if (carbsG != null) 'carbs_g': carbsG,
        if (proteinG != null) 'protein_g': proteinG,
        if (fatG != null) 'fat_g': fatG,
      };
}

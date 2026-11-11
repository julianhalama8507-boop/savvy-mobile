/// Dart models for the Nutrition/Calories world.
///
/// SPEC-011F root-cause fix: this feature previously called a stale
/// `/calories/{workspace_id}/...` contract that never existed on the
/// active backend (see the previous revision of this file's docstring —
/// it pointed at `savvy/api/v1/routers/calories.py`, which is only ever
/// mounted on the separate, legacy, unauthenticated `main.py` entrypoint,
/// never on `savvy.main:app`). The real, already-working, current-
/// architecture domain is `savvy/domain/nutrition/router.py`:
///
///  * `POST   /nutrition/{workspace_id}/log`
///  * `GET    /nutrition/{workspace_id}/log?date=YYYY-MM-DD`
///  * `DELETE /nutrition/{workspace_id}/log/{entry_id}`
///
/// Two real shape differences from the old (dead) contract, both reflected
/// here:
///  * `id` is a UUID string on this domain, not a SQL int.
///  * The backend's `NutritionLogEntry.protein_g/carbs_g/fat_g` columns
///    are `NOT NULL` — there is no `grams`/`kcal_per_100` column at all.
///    A macro the person left blank is sent as `0.0` (an explicit "no
///    macro data provided" under this contract's numeric-only shape), and
///    is never displayed or treated as "confirmed zero nutrition" — see
///    [CalorieLogEntry.hasMacros].
///
/// This feature still owns none of the *daily aggregate* — that remains
/// `MacroSummary` in `features/today/models/today_models.dart`, read from
/// the canonical `GET /today/{workspace_id}`.
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();

/// Mirrors `NutritionLogEntryOut`.
class CalorieLogEntry {
  const CalorieLogEntry({
    required this.id,
    required this.itemName,
    required this.calories,
    required this.date,
    required this.source,
    this.carbsG,
    this.proteinG,
    this.fatG,
    this.provider,
    this.providerExternalId,
    this.quantityValue,
    this.quantityUnit,
  });

  final String id;
  final String itemName;
  final double calories;
  final DateTime date;
  final String source;
  final double? carbsG;
  final double? proteinG;
  final double? fatG;

  /// SPEC-015C — present only for catalog-based entries (`source ==
  /// 'food_search'` or `'barcode_scan'` with real provider data); null for
  /// manual entries. Provenance/display only — the row's kcal/macros above
  /// are already the final, backend-computed snapshot regardless.
  final String? provider;
  final String? providerExternalId;
  final double? quantityValue;
  final String? quantityUnit;

  /// True when at least one macro is a real, nonzero figure. The backend
  /// contract has no "macro not provided" state (the columns are
  /// non-nullable) — a person who left every macro field blank has all
  /// three stored as `0.0`. That is genuinely indistinguishable, under
  /// this contract, from consciously logging zero of each — this getter
  /// therefore only tells the UI "is there something worth showing",
  /// never "the person confirmed zero nutrition".
  bool get hasMacros =>
      (carbsG ?? 0) > 0 || (proteinG ?? 0) > 0 || (fatG ?? 0) > 0;

  factory CalorieLogEntry.fromJson(Map<String, dynamic> json) => CalorieLogEntry(
        id: json['id'] as String? ?? '',
        itemName: json['description'] as String? ?? '',
        calories: _asDouble(json['kcal']),
        date: DateTime.parse(json['logged_at'] as String),
        source: json['source'] as String? ?? 'manual',
        carbsG: _asDouble(json['carbs_g']),
        proteinG: _asDouble(json['protein_g']),
        fatG: _asDouble(json['fat_g']),
        provider: json['provider'] as String?,
        providerExternalId: json['provider_external_id'] as String?,
        quantityValue: json['quantity_value'] == null
            ? null
            : (json['quantity_value'] as num).toDouble(),
        quantityUnit: json['quantity_unit'] as String?,
      );
}

/// The outgoing payload for a manual (or scan-confirmed) log entry —
/// mirrors `NutritionLogEntryCreate`.
///
/// [grams] / [kcalPer100] are kept as fields so the scan flow can still
/// prefill and locally reason about "menge (g)" / the reported per-100g
/// basis exactly as before — but neither is part of the wire contract (the
/// backend has no column for either), so [toJson] never sends them. `kcal`
/// itself is always the direct, already-confirmed absolute calorie figure
/// the person sees and can edit on the confirmation screen — nothing is
/// computed from [grams]/[kcalPer100] on the way out.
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
    this.mealSlot,
    this.clientKey,
    this.loggedAt,
  });

  final String name;
  final double kcal;
  final double? grams;
  /// breakfast | lunch | dinner | snack - only when the person said it.
  final String? mealSlot;
  /// Idempotency key of this confirmation: a retry creates no second entry.
  final String? clientKey;
  /// `yyyy-MM-dd`; null = today on the server.
  final String? loggedAt;
  final double? kcalPer100;
  final String source;
  final double? carbsG;
  final double? proteinG;
  final double? fatG;

  Map<String, dynamic> toJson() => {
        'description': name,
        'kcal': kcal,
        // The backend's protein_g/carbs_g/fat_g columns are NOT NULL —
        // a macro the person left blank is sent as 0.0, an explicit "no
        // macro data" under this numeric-only contract, never a fabricated
        // measurement (see CalorieLogEntry.hasMacros).
        'protein_g': proteinG ?? 0.0,
        'carbs_g': carbsG ?? 0.0,
        'fat_g': fatG ?? 0.0,
        'source': source,
        if (mealSlot != null) 'meal_slot': mealSlot,
        if (clientKey != null) 'client_key': clientKey,
        if (loggedAt != null) 'logged_at': loggedAt,
      };
}

/// Mirrors `NutritionLogDraftOut` — the response of
/// `POST /ai/{workspace_id}/nutrition-log-draft/extract` (POL-57 pre-beta
/// pass). Every number here is an AI ESTIMATE, never a persisted fact: the
/// UI must present it as "KI-Schätzung – bitte kurz prüfen" and let the
/// user edit every field before the existing canonical
/// `POST /nutrition/{workspace_id}/log` (via [FoodLogRequest]) ever runs.
///
/// Unlike [KitchenAuditExtractionResult], there is no local deterministic
/// fallback for this estimate — an unavailable/failed provider is reported
/// honestly via [status] `'unavailable'` with every field `null`, never a
/// fabricated guess (see `run_nutrition_log_draft_extraction`'s docstring
/// on the backend).
class NutritionLogDraftResult {
  const NutritionLogDraftResult({
    this.description,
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

  final String? description;
  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  /// `'ok'` | `'unavailable'`.
  final String status;

  /// `'openai'` | `'unavailable'`.
  final String provider;

  /// True when the gateway was configured and tried, but the provider call
  /// itself failed or timed out ([status] is then `'unavailable'` too).
  final bool degraded;
  final String? errorCode;
  final String? model;
  final String requestId;

  bool get isUnavailable => status == 'unavailable';

  /// A real, reviewable draft exists — as opposed to either "unavailable"
  /// or a genuine "no food identified in this transcript" `'ok'` response
  /// (both leave [description]/[kcal] null).
  bool get hasDraft => status == 'ok' && description != null && kcal != null;

  /// `status`/`provider`/`degraded`/`request_id` are all required by the
  /// real backend contract — a supposedly-successful (200) response
  /// missing one of them is malformed, and this throws rather than
  /// silently substituting a fabricated "ok" state.
  factory NutritionLogDraftResult.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final provider = json['provider'];
    final degraded = json['degraded'];
    final requestId = json['request_id'];
    if (status is! String ||
        provider is! String ||
        degraded is! bool ||
        requestId is! String) {
      throw const FormatException(
          'NutritionLogDraftResult: malformed extraction response — a '
          'required field was missing or had the wrong type.');
    }
    return NutritionLogDraftResult(
      description: json['description'] as String?,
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

/// Northstar Meal Surface contracts (backend `/northstar-meals/...`).
///
/// Strict, immutable parsing: a malformed payload throws [FormatException];
/// optional values stay `null` when the backend does not know them (cook
/// time, nutrition, instructions) - they are never defaulted to 0 or `[]`.
library;

enum MealSlotKind {
  breakfast('breakfast', 'Frühstück'),
  lunch('lunch', 'Mittag'),
  dinner('dinner', 'Abend');

  const MealSlotKind(this.wire, this.label);
  final String wire;
  final String label;

  static MealSlotKind parse(Object? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    throw FormatException('Unknown meal slot: $raw');
  }

  /// The next slot of the day, or `null` after dinner.
  MealSlotKind? get next => switch (this) {
    MealSlotKind.breakfast => MealSlotKind.lunch,
    MealSlotKind.lunch => MealSlotKind.dinner,
    MealSlotKind.dinner => null,
  };
}

/// How the instructions relate to the concrete variant.
enum InstructionsStatus {
  canonical('canonical'),
  none('none'),
  unavailableAfterSwap('unavailable_after_swap');

  const InstructionsStatus(this.wire);
  final String wire;

  static InstructionsStatus parse(Object? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    throw FormatException('Unknown instructions_status: $raw');
  }
}

Map<String, dynamic> _map(Object? raw, String what) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  throw FormatException('$what must be an object');
}

String _string(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('Missing or invalid "$key"');
}

String? _optString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is String) return v;
  throw FormatException('Invalid "$key"');
}

double _number(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is num) return v.toDouble();
  throw FormatException('Missing or invalid "$key"');
}

double? _optNumber(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is num) return v.toDouble();
  throw FormatException('Invalid "$key"');
}

int _int(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is int) return v;
  throw FormatException('Missing or invalid "$key"');
}

int? _optInt(Map<String, dynamic> j, String key) {
  if (j[key] == null) return null;
  return _int(j, key);
}

bool _bool(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is bool) return v;
  throw FormatException('Missing or invalid "$key"');
}

/// A flag the backend contract documents with a default: absent = that
/// default (the caller states it), present = must be a bool.
bool? _optBool(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is bool) return v;
  throw FormatException('Invalid "$key"');
}

class MealLine {
  const MealLine({
    required this.position,
    required this.productKey,
    required this.displayName,
    required this.quantity,
    required this.unit,
    required this.isOptional,
    required this.ingredientRole,
    required this.swappable,
    required this.transformation,
    required this.replacedProductKey,
    this.ingredientKind,
    this.showQuantity = true,
    this.authoredQuantity,
    this.packageCount,
    this.packageSizeAmount,
    this.packageSizeUnit,
  });

  final int position;
  final String productKey;
  final String displayName;
  final double quantity;
  final String unit;
  final bool isOptional;
  final String? ingredientRole;

  /// `yes` | `limited` | `no` | null (unknown).
  final String? swappable;
  final String transformation;
  final String? replacedProductKey;

  /// `food` | `pantry` | `spice` | `untracked`; `null` = not classified.
  final String? ingredientKind;

  /// `false` ONLY for an authored spice: the list shows its name, never an
  /// amount ("Pfeffer", not "Pfeffer 3 ml"). The backend decides this - the
  /// client never infers it from the ingredient name.
  final bool showQuantity;

  /// [quantity] is the EXECUTABLE amount (what is really cooked). When a
  /// confirmed package rounded it, this is the portioned demand it came from
  /// and the package fields describe the package. All `null` = no package.
  final double? authoredQuantity;
  final int? packageCount;
  final double? packageSizeAmount;
  final String? packageSizeUnit;

  bool get canBeSwapped => swappable == 'yes' || swappable == 'limited';

  /// A confirmed package was applied to this line.
  bool get hasPackage =>
      packageCount != null &&
      packageSizeAmount != null &&
      packageSizeUnit != null;

  factory MealLine.fromJson(Object? raw) {
    final j = _map(raw, 'meal line');
    return MealLine(
      position: _int(j, 'position'),
      productKey: _string(j, 'product_key'),
      displayName: _string(j, 'display_name'),
      quantity: _number(j, 'quantity'),
      unit: _string(j, 'unit'),
      isOptional: _bool(j, 'is_optional'),
      ingredientRole: _optString(j, 'ingredient_role'),
      swappable: _optString(j, 'swappable'),
      transformation: _string(j, 'transformation'),
      replacedProductKey: _optString(j, 'replaced_product_key'),
      ingredientKind: _optString(j, 'ingredient_kind'),
      showQuantity: _optBool(j, 'show_quantity') ?? true,
      authoredQuantity: _optNumber(j, 'authored_quantity'),
      packageCount: _optInt(j, 'package_count'),
      packageSizeAmount: _optNumber(j, 'package_size_amount'),
      packageSizeUnit: _optString(j, 'package_size_unit'),
    );
  }
}

/// Role of a meal inside a Meal Prep batch.
enum MealPrepRole {
  /// This meal IS the cooking event; its lines are the TOTAL batch amounts.
  cook('cook'),

  /// A prepared portion of an earlier cook: nothing to cook, no lines.
  portion('portion');

  const MealPrepRole(this.wire);
  final String wire;

  static MealPrepRole? parse(Object? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    throw FormatException('Unknown prep_role: $raw');
  }
}

class MealCard {
  const MealCard({
    required this.planId,
    required this.date,
    required this.slot,
    required this.status,
    required this.name,
    required this.recipeId,
    required this.variantId,
    required this.variantSource,
    required this.servings,
    required this.totalKcal,
    required this.totalProteinG,
    required this.totalCarbsG,
    required this.totalFatG,
    required this.prepMinutes,
    required this.cookMinutes,
    required this.totalMinutes,
    required this.instructions,
    required this.instructionsStatus,
    required this.lines,
    required this.preparedFromMealId,
    this.batchPortions = 1,
    this.prepRole,
    this.prepCookDate,
    this.nutritionPrecision,
    this.isFuture = false,
  });

  final String planId;
  final String date;
  final MealSlotKind slot;
  final String status;
  final String name;
  final String? recipeId;
  final String? variantId;
  final String? variantSource;
  final double? servings;
  final double? totalKcal;
  final double? totalProteinG;
  final double? totalCarbsG;
  final double? totalFatG;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;
  final List<String>? instructions;
  final InstructionsStatus instructionsStatus;
  final List<MealLine> lines;
  final String? preparedFromMealId;

  /// How many meals ONE cooking event feeds (1 = an ordinary meal).
  final int batchPortions;
  final MealPrepRole? prepRole;

  /// `YYYY-MM-DD` of the cook a prepared portion comes from.
  final String? prepCookDate;

  /// `exact` | `recalculated` | `uncertain`; `null` = not assessed.
  final String? nutritionPrecision;

  /// The meal's date is after the server's business day: a Future Plan
  /// Preview. It can be replaced or edited, but not completed yet.
  final bool isFuture;

  bool get isDone => status == 'done';
  bool get isPrepFollowUp => preparedFromMealId != null;

  /// The cooking meal of a Meal Prep batch (its lines are batch totals).
  bool get isBatchCook => prepRole == MealPrepRole.cook && batchPortions > 1;

  /// A prepared portion: eaten, not cooked.
  bool get isPreparedPortion =>
      prepRole == MealPrepRole.portion || isPrepFollowUp;

  factory MealCard.fromJson(Object? raw) {
    final j = _map(raw, 'meal');
    final lines = j['lines'];
    if (lines is! List) throw const FormatException('Missing "lines"');
    final steps = j['instructions'];
    if (steps != null && (steps is! List || steps.any((e) => e is! String))) {
      throw const FormatException('Invalid "instructions"');
    }
    return MealCard(
      planId: _string(j, 'plan_id'),
      date: _string(j, 'date'),
      slot: MealSlotKind.parse(j['slot']),
      status: _string(j, 'status'),
      name: _string(j, 'name'),
      recipeId: _optString(j, 'recipe_id'),
      variantId: _optString(j, 'variant_id'),
      variantSource: _optString(j, 'variant_source'),
      servings: _optNumber(j, 'servings'),
      totalKcal: _optNumber(j, 'total_kcal'),
      totalProteinG: _optNumber(j, 'total_protein_g'),
      totalCarbsG: _optNumber(j, 'total_carbs_g'),
      totalFatG: _optNumber(j, 'total_fat_g'),
      prepMinutes: _optInt(j, 'prep_minutes'),
      cookMinutes: _optInt(j, 'cook_minutes'),
      totalMinutes: _optInt(j, 'total_minutes'),
      instructions:
          steps == null
              ? null
              : List<String>.unmodifiable(steps.cast<String>()),
      instructionsStatus: InstructionsStatus.parse(j['instructions_status']),
      lines: List.unmodifiable(lines.map(MealLine.fromJson)),
      preparedFromMealId: _optString(j, 'prepared_from_meal_id'),
      batchPortions: _optInt(j, 'batch_portions') ?? 1,
      prepRole: MealPrepRole.parse(j['prep_role']),
      prepCookDate: _optString(j, 'prep_cook_date'),
      nutritionPrecision: _optString(j, 'nutrition_precision'),
      isFuture: _optBool(j, 'is_future') ?? false,
    );
  }
}

/// One slot of one day of the plannable horizon.
class HorizonSlot {
  const HorizonSlot({
    required this.slot,
    required this.source,
    required this.recipeName,
    required this.planId,
    required this.coveredByPrepFrom,
    required this.unavailableReason,
  });

  final MealSlotKind slot;

  /// `planned` | `projection` | `completed` | `covered_by_prep` | `unavailable`
  final String source;
  final String? recipeName;
  final String? planId;
  final String? coveredByPrepFrom;
  final String? unavailableReason;

  static const _sources = {
    'planned',
    'projection',
    'completed',
    'covered_by_prep',
    'unavailable',
  };

  factory HorizonSlot.fromJson(Object? raw) {
    final j = _map(raw, 'horizon slot');
    final source = _string(j, 'source');
    if (!_sources.contains(source)) {
      throw FormatException('Unknown horizon slot source: $source');
    }
    return HorizonSlot(
      slot: MealSlotKind.parse(j['slot']),
      source: source,
      recipeName: _optString(j, 'recipe_name'),
      planId: _optString(j, 'plan_id'),
      coveredByPrepFrom: _optString(j, 'covered_by_prep_from'),
      unavailableReason: _optString(j, 'unavailable_reason'),
    );
  }
}

class HorizonDay {
  const HorizonDay({required this.date, required this.slots});

  final String date;
  final List<HorizonSlot> slots;

  factory HorizonDay.fromJson(Object? raw) {
    final j = _map(raw, 'horizon day');
    final slots = j['slots'];
    if (slots is! List) throw const FormatException('Missing "slots"');
    return HorizonDay(
      date: _string(j, 'date'),
      slots: List.unmodifiable(slots.map(HorizonSlot.fromJson)),
    );
  }
}

/// Today plus the next plannable days, as the SERVER sees them. [today] is
/// the server's business day (APP_TIMEZONE) - the date strip is anchored on
/// it, never on the device clock.
class MealHorizon {
  const MealHorizon({
    required this.today,
    required this.lastPlannableDate,
    required this.days,
  });

  final String today;
  final String lastPlannableDate;
  final List<HorizonDay> days;

  /// The selectable dates, in order (today first).
  List<String> get dates => [for (final d in days) d.date];

  factory MealHorizon.fromJson(Object? raw) {
    final j = _map(raw, 'horizon');
    final days = j['days'];
    if (days is! List || days.isEmpty) {
      throw const FormatException('Missing "days"');
    }
    return MealHorizon(
      today: _string(j, 'today'),
      lastPlannableDate: _string(j, 'last_plannable_date'),
      days: List.unmodifiable(days.map(HorizonDay.fromJson)),
    );
  }
}

/// Result of `POST .../horizon/ensure`.
class EnsuredHorizon {
  const EnsuredHorizon({required this.newlyPlanned, required this.horizon});

  final int newlyPlanned;
  final MealHorizon horizon;

  factory EnsuredHorizon.fromJson(Object? raw) {
    final j = _map(raw, 'ensured horizon');
    return EnsuredHorizon(
      newlyPlanned: _int(j, 'newly_planned'),
      horizon: MealHorizon.fromJson(j['horizon']),
    );
  }
}

/// One slot of the day: a concrete meal, or an honest reason there is none.
class MealSlotState {
  const MealSlotState({
    required this.slot,
    required this.meal,
    required this.unavailableReason,
  });

  final MealSlotKind slot;
  final MealCard? meal;
  final String? unavailableReason;

  factory MealSlotState.fromJson(Object? raw) {
    final j = _map(raw, 'slot');
    final meal = j['meal'];
    return MealSlotState(
      slot: MealSlotKind.parse(j['slot']),
      meal: meal == null ? null : MealCard.fromJson(meal),
      unavailableReason: _optString(j, 'unavailable_reason'),
    );
  }
}

class MealDay {
  const MealDay({required this.date, required this.slots});

  final String date;
  final List<MealSlotState> slots;

  factory MealDay.fromJson(Object? raw) {
    final j = _map(raw, 'day');
    final slots = j['slots'];
    if (slots is! List) throw const FormatException('Missing "slots"');
    return MealDay(
      date: _string(j, 'date'),
      slots: List.unmodifiable(slots.map(MealSlotState.fromJson)),
    );
  }
}

enum MealEditMode {
  oneTime('one_time'),
  permanent('permanent');

  const MealEditMode(this.wire);
  final String wire;
}

/// One requested change; `position` is the line position of the CURRENT variant.
class MealEditChange {
  const MealEditChange.quantity({
    required this.position,
    required double this.quantity,
  }) : replacementProductKey = null,
       type = 'quantity';
  const MealEditChange.swap({
    required this.position,
    required String this.replacementProductKey,
    this.quantity,
  }) : type = 'swap';

  final String type;
  final int position;
  final double? quantity;
  final String? replacementProductKey;

  Map<String, dynamic> toJson() => {
    'type': type,
    'position': position,
    if (quantity != null) 'quantity': quantity,
    if (replacementProductKey != null)
      'replacement_product_key': replacementProductKey,
  };
}

enum MealEditStatus { applied, confirmationRequired, rejected, stale }

class MealEditResult {
  const MealEditResult({
    required this.status,
    required this.reason,
    required this.meal,
    required this.permanentVariantId,
  });

  final MealEditStatus status;
  final String? reason;
  final MealCard? meal;
  final String? permanentVariantId;

  factory MealEditResult.fromJson(Object? raw) {
    final j = _map(raw, 'edit result');
    final status = switch (j['status']) {
      'applied' => MealEditStatus.applied,
      'confirmation_required' => MealEditStatus.confirmationRequired,
      'rejected' => MealEditStatus.rejected,
      'stale' => MealEditStatus.stale,
      final other => throw FormatException('Unknown edit status: $other'),
    };
    final meal = j['meal'];
    return MealEditResult(
      status: status,
      reason: _optString(j, 'reason'),
      meal: meal == null ? null : MealCard.fromJson(meal),
      permanentVariantId: _optString(j, 'permanent_variant_id'),
    );
  }
}

enum MealRefreshStatus { refreshed, noAlternative, stale }

class MealRefreshResult {
  const MealRefreshResult({required this.status, required this.meal});

  final MealRefreshStatus status;
  final MealCard meal;

  factory MealRefreshResult.fromJson(Object? raw) {
    final j = _map(raw, 'refresh result');
    final status = switch (j['status']) {
      'refreshed' => MealRefreshStatus.refreshed,
      'no_alternative' => MealRefreshStatus.noAlternative,
      'stale' => MealRefreshStatus.stale,
      final other => throw FormatException('Unknown refresh status: $other'),
    };
    return MealRefreshResult(
      status: status,
      meal: MealCard.fromJson(j['meal']),
    );
  }
}

class SwapCandidate {
  const SwapCandidate({
    required this.productKey,
    required this.displayName,
    required this.requiresConfirmation,
  });

  final String productKey;
  final String displayName;
  final bool requiresConfirmation;

  factory SwapCandidate.fromJson(Object? raw) {
    final j = _map(raw, 'swap candidate');
    return SwapCandidate(
      productKey: _string(j, 'product_key'),
      displayName: _string(j, 'display_name'),
      requiresConfirmation: _bool(j, 'requires_confirmation'),
    );
  }
}

class MealPrepSettings {
  const MealPrepSettings({
    required this.enabled,
    required this.lunchFollowUpDays,
    required this.maxFollowUpDays,
    required this.notice,
  });

  final bool enabled;
  final int lunchFollowUpDays;
  final int maxFollowUpDays;
  final String notice;

  factory MealPrepSettings.fromJson(Object? raw) {
    final j = _map(raw, 'meal prep settings');
    return MealPrepSettings(
      enabled: _bool(j, 'enabled'),
      lunchFollowUpDays: _int(j, 'lunch_follow_up_days'),
      maxFollowUpDays: _int(j, 'max_follow_up_days'),
      notice: _string(j, 'notice'),
    );
  }
}

/// German, user-facing text for the backend's typed rejection / unavailable
/// reasons. Unknown reasons fall back to a neutral message - never to a
/// guess about what happened.
String mealReasonMessage(String? reason) => switch (reason) {
  'nutrition_reference_required' =>
    'Für diese Zutat sind keine Nährwerte hinterlegt – die Menge lässt sich hier nicht sicher ändern.',
  'source_not_swappable' => 'Diese Zutat lässt sich nicht ersetzen.',
  'replacement_not_a_safe_candidate' =>
    'Dieser Ersatz passt nicht sicher zu dieser Zutat und deiner Ernährung.',
  'unverifiable_restrictions' =>
    'Mit deinen Einschränkungen kann POLAWARE einen Austausch nicht sicher prüfen.',
  'discrete_quantity_must_be_whole' => 'Stückzahlen müssen ganze Zahlen sein.',
  'invalid_quantity' => 'Die Menge muss größer als 0 sein.',
  'invalid_result' => 'Das Ergebnis wäre nicht gültig.',
  'bls_reference_unusable' ||
  'bls_row_missing' ||
  'bls_macros_incomplete' ||
  'missing_nutrition_reference' =>
    'Die Nährwerte dieser Zutat sind unvollständig – die Änderung wird nicht gespeichert.',
  'missing_swap_metadata' =>
    'Für diese Zutat fehlen Angaben für einen sicheren Austausch.',
  'variant_changed' => 'Das Essen hat sich geändert. Bitte erneut versuchen.',
  'no_eligible_recipe' =>
    'Es gibt noch kein passendes Rezept. Speichere Rezepte, dann schlage ich dir etwas vor.',
  'missing_confirmed_nutrition_baseline' =>
    'Bestätige zuerst dein Ernährungsziel, dann kann ich Portionen passend berechnen.',
  'no_remaining_nutrition_budget' =>
    'Für diese Mahlzeit ist heute kein Kalorienbudget mehr übrig.',
  _ => 'Das konnte gerade nicht geprüft werden.',
};

/// Text for a slot that has no concrete meal (the decision-side reasons).
String slotUnavailableMessage(String? reason) => switch (reason) {
  'unverifiable_restrictions' =>
    'Mit Einschränkungen kann POLAWARE noch keine sichere Auswahl treffen.',
  _ => mealReasonMessage(reason),
};

/// Share of the user's DAILY calorie target that one meal covers, rounded to
/// the nearest 5 percentage points (14 % -> 15 %, 12 % -> 10 %).
///
/// Returns `null` - never a made-up number - when the meal's kcal or the daily
/// target is unknown, zero or not finite. Internal kcal data is untouched.
int? dailyCalorieSharePercent({
  required double? mealKcal,
  required num? dailyTargetKcal,
}) {
  if (mealKcal == null || dailyTargetKcal == null) return null;
  final target = dailyTargetKcal.toDouble();
  if (!mealKcal.isFinite || !target.isFinite) return null;
  if (mealKcal <= 0 || target <= 0) return null;
  final raw = mealKcal / target * 100;
  return (raw / 5).round() * 5;
}

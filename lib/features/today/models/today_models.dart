/// Dart models mirroring the backend Pydantic schemas in
/// `savvy/domain/today/schemas.py` for the Today (North Star) domain:
/// `TodayOut`, `RecommendationOut`, `NextBestActionOut`, `MealPlanItemOut`,
/// `MacroSummaryOut`, `StatusTile`, `MagicTapResult`, `Deduction`.
library;

import 'package:flutter/foundation.dart' show debugPrint;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// SPEC-003.1 forward-compatible macronutrient payload of a recipe.
///
/// The wire format anticipates the SPEC-004 OpenFoodFacts / AI-recipe JSON
/// (`protein_g`, `carbs_g`, `fat_g`). Until the backend ships those fields,
/// [MealNutrition.estimateFromKcal] derives a deterministic estimate from
/// the recipe's kcal using the standard 30/40/30 macro split — clearly
/// flagged via [isEstimated] so the UI can label it as "≈".
class MealNutrition {
  const MealNutrition({
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.isEstimated,
  });

  final double proteinG;
  final double carbsG;
  final double fatG;

  /// True when the values were derived client-side instead of delivered by
  /// the API — the UI prefixes such values with "≈".
  final bool isEstimated;

  /// Standard macro split (30% protein / 40% carbs / 30% fat;
  /// 4 kcal per g protein & carbs, 9 kcal per g fat).
  factory MealNutrition.estimateFromKcal(int kcal) => MealNutrition(
        proteinG: kcal * 0.30 / 4,
        carbsG: kcal * 0.40 / 4,
        fatG: kcal * 0.30 / 9,
        isEstimated: true,
      );
}

/// Mirrors `RecipeOut` — extended in SPEC-003.1 with forward-compatible
/// optional media & macro fields so the SPEC-004 OpenFoodFacts / AI-recipe
/// JSON plugs in without touching any UI code.
class Recipe {
  const Recipe({
    required this.id,
    required this.name,
    required this.mealType,
    required this.kcal,
    required this.minutes,
    required this.stepsText,
    required this.tags,
    this.imageUrl,
    this.proteinG,
    this.carbsG,
    this.fatG,
  });

  final int id;
  final String name;
  final String mealType;
  final int kcal;
  final int minutes;
  final String stepsText;
  final String tags;

  /// Optional recipe hero image (SPEC-004: OpenFoodFacts / AI generated).
  /// Null today → the UI renders the aesthetic gradient placeholder.
  final String? imageUrl;

  /// Optional macros straight from the API (SPEC-004). Null today.
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  /// The step-by-step preparation overview, split from [stepsText].
  /// Handles both newline-separated and sentence-separated backend formats.
  List<String> get steps {
    final raw = stepsText.trim();
    if (raw.isEmpty) return const <String>[];
    // A lone trailing period is noise in a numbered step list; "!"/"?"
    // carry tone and stay.
    String clean(String s) {
      final t = s.trim();
      return t.endsWith('.') ? t.substring(0, t.length - 1).trimRight() : t;
    }

    final byLine = raw
        .split(RegExp(r'[\n\r]+'))
        .map(clean)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (byLine.length > 1) return byLine;
    return raw
        .split(RegExp(r'(?<=[.!?])\s+'))
        .map(clean)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  /// Macronutrients — API values when present, deterministic kcal-derived
  /// estimate otherwise (never dummy/random data).
  MealNutrition get nutrition {
    final p = proteinG;
    final c = carbsG;
    final f = fatG;
    if (p != null && c != null && f != null) {
      return MealNutrition(
          proteinG: p, carbsG: c, fatG: f, isEstimated: false);
    }
    return MealNutrition.estimateFromKcal(kcal);
  }

  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(
        id: _asInt(json['id']),
        name: json['name'] as String? ?? '',
        mealType: json['meal_type'] as String? ?? '',
        kcal: _asInt(json['kcal']),
        minutes: _asInt(json['minutes']),
        stepsText: json['steps_text'] as String? ?? '',
        tags: json['tags'] as String? ?? '',
        imageUrl: json['image_url'] as String?,
        proteinG:
            json['protein_g'] == null ? null : _asDouble(json['protein_g']),
        carbsG: json['carbs_g'] == null ? null : _asDouble(json['carbs_g']),
        fatG: json['fat_g'] == null ? null : _asDouble(json['fat_g']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'meal_type': mealType,
        'kcal': kcal,
        'minutes': minutes,
        'steps_text': stepsText,
        'tags': tags,
        if (imageUrl != null) 'image_url': imageUrl,
        if (proteinG != null) 'protein_g': proteinG,
        if (carbsG != null) 'carbs_g': carbsG,
        if (fatG != null) 'fat_g': fatG,
      };
}

/// Mirrors `TodayPlannedFocusOut`: the one planned meal Today leads with.
/// Every ingredient field is nullable on purpose — `null` means the backend
/// could not read a recipe for this meal (unknown), never "0 available".
class TodayPlannedFocus {
  const TodayPlannedFocus({
    required this.mealId,
    required this.recipeId,
    required this.name,
    required this.slot,
    required this.servings,
    required this.overdue,
    required this.ingredientsTotal,
    required this.ingredientsAvailable,
    required this.missingIngredientNames,
    required this.makeable,
    required this.otherPendingCount,
  });

  final String mealId;
  final String? recipeId;
  final String name;
  final String slot;
  final int servings;
  final bool overdue;
  final int? ingredientsTotal;
  final int? ingredientsAvailable;
  final List<String> missingIngredientNames;
  final bool? makeable;
  final int otherPendingCount;

  factory TodayPlannedFocus.fromJson(Map<String, dynamic> json) =>
      TodayPlannedFocus(
        mealId: json['meal_id'] as String? ?? '',
        recipeId: json['recipe_id'] as String?,
        name: json['name'] as String? ?? '',
        slot: json['slot'] as String? ?? '',
        servings: (json['servings'] as num?)?.toInt() ?? 1,
        overdue: json['overdue'] as bool? ?? false,
        ingredientsTotal: (json['ingredients_total'] as num?)?.toInt(),
        ingredientsAvailable: (json['ingredients_available'] as num?)?.toInt(),
        missingIngredientNames:
            (json['missing_ingredient_names'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        makeable: json['makeable'] as bool?,
        otherPendingCount: (json['other_pending_count'] as num?)?.toInt() ?? 0,
      );
}

/// Mirrors `MealPlanOut`.
class MealPlanItem {
  const MealPlanItem({
    required this.id,
    required this.date,
    required this.slot,
    required this.recipeId,
    required this.status,
    required this.plannedKcal,
    this.restrictionsUnreviewed = false,
  });

  final String id;
  final DateTime date;
  final String slot;
  // SPEC-012A: the backend's MealPlanItem.id / recipe_id are UUID strings,
  // not ints — this used to be typed `int?` from before any recipe domain
  // existed, when recipe_id was hardcoded null and never actually parsed.
  // Now that /meals lets a real recipe_id be set, keeping the old int type
  // would throw at parse time the first time this field is non-null.
  final String? recipeId;
  final String status;
  final int plannedKcal;

  /// POL-82: the backend cannot vouch for this still-planned meal because a
  /// relevant person has dietary restrictions (no allergen data exists).
  /// Absent on an older backend = `false`, which must be read as "no
  /// statement", never as "suitable".
  final bool restrictionsUnreviewed;

  bool get isPending => status == 'pending';
  bool get isDone => status == 'done';

  factory MealPlanItem.fromJson(Map<String, dynamic> json) => MealPlanItem(
        id: json['id'] as String? ?? '',
        date: DateTime.parse(json['date'] as String),
        slot: json['slot'] as String? ?? '',
        recipeId: json['recipe_id'] as String?,
        status: json['status'] as String? ?? '',
        plannedKcal: _asInt(json['planned_kcal']),
        restrictionsUnreviewed: json['restrictions_unreviewed'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String().split('T').first,
        'slot': slot,
        'recipe_id': recipeId,
        'status': status,
        'planned_kcal': plannedKcal,
        'restrictions_unreviewed': restrictionsUnreviewed,
      };
}

/// Mirrors `RecommendationOut` — the single North Star decision.
class Recommendation {
  const Recommendation({this.planId, this.slot, this.recipe, this.reason});

  final int? planId;
  final String? slot;
  final Recipe? recipe;
  final String? reason;

  bool get hasRecommendation => planId != null && recipe != null;

  factory Recommendation.fromJson(Map<String, dynamic> json) => Recommendation(
        planId: json['plan_id'] == null ? null : _asInt(json['plan_id']),
        slot: json['slot'] as String?,
        recipe: json['recipe'] == null
            ? null
            : Recipe.fromJson(json['recipe'] as Map<String, dynamic>),
        reason: json['reason'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'plan_id': planId,
        'slot': slot,
        'recipe': recipe?.toJson(),
        'reason': reason,
      };
}

/// Closed set of Next Best Action candidate types — mirrors the backend's
/// `NextBestActionType` enum exactly. Deliberately closed (not a raw
/// String) so an unrecognized value is caught once, in
/// [NextBestAction.fromJson], rather than compared ad-hoc at every call
/// site.
enum NextBestActionType {
  expiry,
  shoppingShortfall,
  nutritionGap,
  plannedMeal,
  // SPEC-016C: a fresh, not-yet-planned recipe that is fully makeable now
  // and uses at least one urgent-expiry inventory row.
  recipeSuggestion,
}

NextBestActionType? _parseNextBestActionType(String? raw) => switch (raw) {
      'expiry' => NextBestActionType.expiry,
      'shopping_shortfall' => NextBestActionType.shoppingShortfall,
      'nutrition_gap' => NextBestActionType.nutritionGap,
      'planned_meal' => NextBestActionType.plannedMeal,
      'recipe_suggestion' => NextBestActionType.recipeSuggestion,
      _ => null,
    };

/// SPEC-025A: the exact wire value the backend's `NextBestActionType` enum
/// expects back on every lifecycle write (`shown`/`dismiss`/`snooze`/
/// `feedback`/`accept`) — the inverse of [_parseNextBestActionType].
extension NextBestActionTypeWire on NextBestActionType {
  String get wireValue => switch (this) {
        NextBestActionType.expiry => 'expiry',
        NextBestActionType.shoppingShortfall => 'shopping_shortfall',
        NextBestActionType.nutritionGap => 'nutrition_gap',
        NextBestActionType.plannedMeal => 'planned_meal',
        NextBestActionType.recipeSuggestion => 'recipe_suggestion',
      };
}

/// Domain-semantic navigation target — mirrors `NextBestActionDestination`.
/// Never a UI route string; see `NextBestActionCard` for how this maps onto
/// `selectedTabProvider`. SPEC-016B: `today` routes back to Today's own
/// meal timeline (`planned_meal` only) rather than to another world.
/// SPEC-016C: `recipes` routes to the Recipes screen (`recipe_suggestion`
/// only) — there is no bottom-nav tab for it, so the client pushes the
/// screen directly instead of switching tabs (see `NextBestActionCard`).
enum NextBestActionDestination { kitchen, shopping, nutrition, today, recipes }

NextBestActionDestination? _parseDestination(String? raw) => switch (raw) {
      'kitchen' => NextBestActionDestination.kitchen,
      'shopping' => NextBestActionDestination.shopping,
      'nutrition' => NextBestActionDestination.nutrition,
      'today' => NextBestActionDestination.today,
      'recipes' => NextBestActionDestination.recipes,
      _ => null,
    };

/// Mirrors `NextBestActionReasonFacts` — the exact canonical facts behind
/// [NextBestAction.reason]. Every field is optional; only the ones relevant
/// to this candidate's [NextBestActionType] are ever populated server-side
/// (see `savvy/domain/today/decision.py`) — never fabricated client-side.
class NextBestActionReasonFacts {
  const NextBestActionReasonFacts({
    this.count,
    this.itemNames,
    this.nearestDaysUntilExpiry,
    this.recipeNames,
    this.remainingProteinG,
    this.recipeName,
    this.expiringItemNames,
    this.previewKcal,
    this.previewProteinG,
  });

  final int? count;
  final List<String>? itemNames;
  final int? nearestDaysUntilExpiry;
  final List<String>? recipeNames;
  final double? remainingProteinG;
  // SPEC-016B (planned_meal only).
  final String? recipeName;
  final List<String>? expiringItemNames;
  // SPEC-025C: truthful consequence preview — ONLY ever non-null when the
  // backend's own canonical nutrition fact actually exists (a planned
  // meal's already-stored kcal/protein, or a recipe's optional nutrition
  // snapshot). `null` means "unknown", never rendered as `0`.
  final double? previewKcal;
  final double? previewProteinG;

  factory NextBestActionReasonFacts.fromJson(Map<String, dynamic> json) =>
      NextBestActionReasonFacts(
        count: json['count'] == null ? null : _asInt(json['count']),
        itemNames: (json['item_names'] as List<dynamic>?)
            ?.map((e) => e as String)
            .toList(),
        nearestDaysUntilExpiry: json['nearest_days_until_expiry'] == null
            ? null
            : _asInt(json['nearest_days_until_expiry']),
        recipeNames: (json['recipe_names'] as List<dynamic>?)
            ?.map((e) => e as String)
            .toList(),
        remainingProteinG: json['remaining_protein_g'] == null
            ? null
            : _asDouble(json['remaining_protein_g']),
        recipeName: json['recipe_name'] as String?,
        expiringItemNames: (json['expiring_item_names'] as List<dynamic>?)
            ?.map((e) => e as String)
            .toList(),
        previewKcal: json['preview_kcal'] == null
            ? null
            : _asDouble(json['preview_kcal']),
        previewProteinG: json['preview_protein_g'] == null
            ? null
            : _asDouble(json['preview_protein_g']),
      );

  /// SPEC-025A: echoed back, unmodified, as the optional audit snapshot on
  /// `POST .../next-best-action/shown` — the server never trusts this as
  /// authoritative (see `today/actions_service.py`); it is purely
  /// descriptive. Only the fields this candidate's [NextBestActionType]
  /// actually populated are non-null — nothing here is ever fabricated
  /// client-side.
  Map<String, dynamic> toJson() => {
        if (count != null) 'count': count,
        if (itemNames != null) 'item_names': itemNames,
        if (nearestDaysUntilExpiry != null)
          'nearest_days_until_expiry': nearestDaysUntilExpiry,
        if (recipeNames != null) 'recipe_names': recipeNames,
        if (remainingProteinG != null) 'remaining_protein_g': remainingProteinG,
        if (recipeName != null) 'recipe_name': recipeName,
        if (expiringItemNames != null) 'expiring_item_names': expiringItemNames,
      };
}

/// Mirrors `NextBestActionActionOut` — the typed navigation payload.
/// [destination] is domain semantics only; [itemIds] are real,
/// already-authorized source-domain row ids this candidate is about (e.g.
/// Inventory item ids for `expiry`), empty when the candidate routes to a
/// whole world rather than a specific row. [planId]/[recipeId] (SPEC-016B,
/// `planned_meal` only) are the specific `MealPlanItem`/`Recipe` UUIDs —
/// kept as their own optional String fields rather than overloaded into
/// [itemIds], which is typed for Inventory's integer ids.
class NextBestActionActionPayload {
  const NextBestActionActionPayload({
    required this.destination,
    required this.itemIds,
    this.planId,
    this.recipeId,
  });

  final NextBestActionDestination destination;
  final List<int> itemIds;
  final String? planId;
  final String? recipeId;

  factory NextBestActionActionPayload.fromJson(Map<String, dynamic> json) =>
      NextBestActionActionPayload(
        // An unrecognized/missing destination has no safe UI meaning to
        // fall back to silently, but this payload only ever exists nested
        // inside an already-type-checked NextBestAction — falling back to
        // `kitchen` here can't actually happen for a recognized backend
        // response; kept total (non-nullable) purely so the outer model
        // stays simple.
        destination: _parseDestination(json['destination'] as String?) ??
            NextBestActionDestination.kitchen,
        itemIds: (json['item_ids'] as List<dynamic>? ?? const [])
            .map((e) => _asInt(e))
            .toList(),
        planId: json['plan_id'] as String?,
        recipeId: json['recipe_id'] as String?,
      );

  /// SPEC-025A: echoed back verbatim on `POST .../next-best-action/accept`
  /// so the backend can re-derive this exact candidate's target identity
  /// and verify it against the submitted `recommendation_fingerprint`
  /// before invoking any canonical domain command — see
  /// `today/actions_service.py::verify_accept_target`. Never edited
  /// client-side between receiving it from `GET /today` and sending it
  /// back here.
  Map<String, dynamic> toJson() => {
        'destination': _destinationWireValue(destination),
        'item_ids': itemIds,
        'plan_id': planId,
        'recipe_id': recipeId,
      };
}

String _destinationWireValue(NextBestActionDestination destination) =>
    switch (destination) {
      NextBestActionDestination.kitchen => 'kitchen',
      NextBestActionDestination.shopping => 'shopping',
      NextBestActionDestination.nutrition => 'nutrition',
      NextBestActionDestination.today => 'today',
      NextBestActionDestination.recipes => 'recipes',
    };

/// SPEC-025C: one PERSONAL explanation entry — closed vocabulary only
/// (mirrors `today/schemas.py::PersonalFitReason`). Never rendered as
/// free-form prose; the UI maps [code] to a fixed, translated label.
class PersonalFitReason {
  const PersonalFitReason({
    required this.code,
    required this.evidenceCount,
    required this.windowDays,
  });

  final String code;
  final int evidenceCount;
  final int windowDays;

  factory PersonalFitReason.fromJson(Map<String, dynamic> json) =>
      PersonalFitReason(
        code: json['code'] as String? ?? '',
        evidenceCount: _asInt(json['evidence_count']),
        windowDays: _asInt(json['window_days']),
      );
}

/// Mirrors `NextBestActionOut` — SPEC-016A's canonical, cross-domain
/// Decision Layer contract: exactly one deterministic, explainable top
/// candidate (see `savvy/domain/today/decision.py`). This is the field the
/// Today UI now builds its hero card around; `Recommendation` below is
/// legacy compatibility only.
class NextBestAction {
  const NextBestAction({
    required this.type,
    required this.title,
    required this.reason,
    required this.reasonFacts,
    required this.action,
    required this.recommendationFingerprint,
    this.personalFitReasons = const [],
    this.contextEffects = const [],
  });

  final NextBestActionType type;
  final String title;
  final String reason;
  final NextBestActionReasonFacts reasonFacts;
  final NextBestActionActionPayload action;

  /// SPEC-025A (corrected): stable, deterministic identity for WHAT this
  /// recommendation is (see `today/identity.py`) — never random, never
  /// derived from [title]/[reason]. This is NOT an exposure id: `GET
  /// /today` never mints or returns one (it stays strictly read-only) —
  /// an exposure is created only by `TodayController.recordShownOnce`,
  /// which calls `POST .../next-best-action/shown` exactly when this card
  /// is actually presented and receives a server-issued `exposure_id` in
  /// return. See `TodayController`'s module docstring for the full model.
  final String recommendationFingerprint;

  /// SPEC-025C: PERSONAL explanation entries — viewer-specific,
  /// event-derived, minimum-evidence-gated. Empty whenever the backend
  /// found no qualifying evidence; never computed or guessed client-side
  /// (see `mobile_c` scope rule: mobile may only DISPLAY this).
  final List<PersonalFitReason> personalFitReasons;

  /// SPEC-025B: which ephemeral context flags (`no_cooking_active`/
  /// `away_active`) were active for THIS exact decision — purely
  /// descriptive, echoed back from the request the client itself sent.
  final List<String> contextEffects;

  /// Returns `null` for a missing action AND for a `type` this client
  /// build doesn't recognize — SPEC-016A's forward/backward-compatibility
  /// rule: an unsupported candidate type must never crash the whole Today
  /// parse. The rest of [TodayResponse] still parses normally either way;
  /// the UI simply falls back to its calm empty state.
  static NextBestAction? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final type = _parseNextBestActionType(json['type'] as String?);
    if (type == null) {
      assert(() {
        debugPrint(
            'NextBestAction: unsupported type "${json['type']}" — ignoring, '
            'rest of Today still parses.');
        return true;
      }());
      return null;
    }
    return NextBestAction(
      type: type,
      title: json['title'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
      reasonFacts: NextBestActionReasonFacts.fromJson(
          json['reason_facts'] as Map<String, dynamic>? ?? const {}),
      action: NextBestActionActionPayload.fromJson(
          json['action'] as Map<String, dynamic>? ?? const {}),
      recommendationFingerprint:
          json['recommendation_fingerprint'] as String? ?? '',
      personalFitReasons: (json['personal_fit_reasons'] as List<dynamic>?)
              ?.map((e) => PersonalFitReason.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      contextEffects: (json['context_effects'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          const [],
    );
  }
}

/// SPEC-025B: the closed, ephemeral context vocabulary — mirrors the
/// backend's `TodayContextOption` exactly. Explicit, request-scoped only:
/// NEVER persisted to `SharedPreferences` or any user profile — see
/// `TodayController`'s context state for where this actually lives (a
/// plain in-memory `Set`, reset whenever the controller itself is
/// recreated, i.e. whenever the Today screen is freshly opened).
enum TodayContext { noCooking, away }

extension TodayContextWire on TodayContext {
  String get wireValue => switch (this) {
        TodayContext.noCooking => 'no_cooking',
        TodayContext.away => 'away',
      };

  /// Short, low-friction German label for the context chip row.
  String get label => switch (this) {
        TodayContext.noCooking => 'Kein Kochen',
        TodayContext.away => 'Unterwegs',
      };
}

/// SPEC-025A: the closed dismiss-reason vocabulary — mirrors the backend's
/// `TodayActionDismissReason` exactly. No free-text reason in V1.
enum DismissReason {
  tooMuchEffort,
  dontWantThis,
  notNow,
  ingredientMissing,
  alreadyDone,
}

extension DismissReasonWire on DismissReason {
  String get wireValue => switch (this) {
        DismissReason.tooMuchEffort => 'too_much_effort',
        DismissReason.dontWantThis => 'dont_want_this',
        DismissReason.notNow => 'not_now',
        DismissReason.ingredientMissing => 'ingredient_missing',
        DismissReason.alreadyDone => 'already_done',
      };

  /// Short, low-friction German label for the dismiss sheet.
  String get label => switch (this) {
        DismissReason.tooMuchEffort => 'Zu aufwendig',
        DismissReason.dontWantThis => 'Keine Lust darauf',
        DismissReason.notNow => 'Jetzt nicht',
        DismissReason.ingredientMissing => 'Zutat fehlt',
        DismissReason.alreadyDone => 'Schon erledigt',
      };
}

/// SPEC-025A: the closed semantic snooze-window vocabulary — mirrors the
/// backend's `TodayActionSnoozeWindow` exactly. Semantic windows, never a
/// raw timestamp the user would have to pick.
enum SnoozeWindow { laterToday, tomorrow, thisWeek }

extension SnoozeWindowWire on SnoozeWindow {
  String get wireValue => switch (this) {
        SnoozeWindow.laterToday => 'later_today',
        SnoozeWindow.tomorrow => 'tomorrow',
        SnoozeWindow.thisWeek => 'this_week',
      };

  String get label => switch (this) {
        SnoozeWindow.laterToday => 'Später heute',
        SnoozeWindow.tomorrow => 'Morgen',
        SnoozeWindow.thisWeek => 'Diese Woche',
      };
}

/// Mirrors `TodayActionEventOut` — the ack response for
/// shown/dismiss/snooze/feedback.
class TodayActionEventResult {
  const TodayActionEventResult({
    required this.id,
    required this.eventType,
    required this.exposureId,
  });

  final int id;
  final String eventType;
  final String exposureId;

  factory TodayActionEventResult.fromJson(Map<String, dynamic> json) =>
      TodayActionEventResult(
        id: _asInt(json['id']),
        eventType: json['event_type'] as String? ?? '',
        exposureId: json['exposure_id'] as String? ?? '',
      );
}

/// Mirrors `TodayActionAcceptOut`. [completed]/[loggedKcal] are only ever
/// true/non-null for `planned_meal`, where the backend actually invoked
/// the canonical Meal Completion command and it actually succeeded — see
/// `today/actions_service.py::accept_recommendation`. Every other type is
/// navigation-only: [completed] stays false, never fabricated client-side.
class TodayActionAcceptResult {
  const TodayActionAcceptResult({
    required this.accepted,
    required this.completed,
    this.loggedKcal,
  });

  final bool accepted;
  final bool completed;
  final double? loggedKcal;

  factory TodayActionAcceptResult.fromJson(Map<String, dynamic> json) =>
      TodayActionAcceptResult(
        accepted: json['accepted'] as bool? ?? false,
        completed: json['completed'] as bool? ?? false,
        loggedKcal: json['logged_kcal'] == null
            ? null
            : _asDouble(json['logged_kcal']),
      );
}

/// Mirrors `MacroSummary` — calories + macro targets for today.
class MacroSummary {
  const MacroSummary({
    required this.total,
    required this.goal,
    required this.remaining,
    required this.pct,
    required this.over,
    required this.carbs,
    required this.protein,
    required this.fat,
    required this.carbsGoal,
    required this.proteinGoal,
    required this.fatGoal,
  });

  final double total;
  final int goal;
  final double remaining;
  final double pct;
  final bool over;
  final double carbs;
  final double protein;
  final double fat;
  final int carbsGoal;
  final int proteinGoal;
  final int fatGoal;

  factory MacroSummary.fromJson(Map<String, dynamic> json) => MacroSummary(
        total: _asDouble(json['total']),
        goal: _asInt(json['goal']),
        remaining: _asDouble(json['remaining']),
        pct: _asDouble(json['pct']),
        over: json['over'] as bool? ?? false,
        carbs: _asDouble(json['carbs']),
        protein: _asDouble(json['protein']),
        fat: _asDouble(json['fat']),
        carbsGoal: _asInt(json['carbs_goal']),
        proteinGoal: _asInt(json['protein_goal']),
        fatGoal: _asInt(json['fat_goal']),
      );

  Map<String, dynamic> toJson() => {
        'total': total,
        'goal': goal,
        'remaining': remaining,
        'pct': pct,
        'over': over,
        'carbs': carbs,
        'protein': protein,
        'fat': fat,
        'carbs_goal': carbsGoal,
        'protein_goal': proteinGoal,
        'fat_goal': fatGoal,
      };
}

/// Mirrors `StatusTile` — one of the 4 grid tiles.
class StatusTileData {
  const StatusTileData({
    required this.key,
    required this.label,
    required this.value,
    required this.hint,
  });

  /// Backend keys: `budget`, `calories`, `expiry`, `shopping`.
  final String key;
  final String label;
  final String value;
  final String hint;

  factory StatusTileData.fromJson(Map<String, dynamic> json) => StatusTileData(
        key: json['key'] as String? ?? '',
        label: json['label'] as String? ?? '',
        value: json['value'] as String? ?? '',
        hint: json['hint'] as String? ?? '',
      );

  Map<String, dynamic> toJson() =>
      {'key': key, 'label': label, 'value': value, 'hint': hint};
}

/// Mirrors `TodayOut` — the full North Star payload.
class TodayResponse {
  const TodayResponse({
    required this.workspaceId,
    required this.date,
    required this.dayState,
    required this.recommendation,
    required this.nextBestAction,
    this.alternatives = const [],
    required this.tiles,
    required this.macros,
    required this.plan,
    this.plannedFocus,
  });

  final String workspaceId;
  final DateTime date;

  /// e.g. `LUNCH_PENDING` or `DAY_COMPLETE`.
  final String dayState;

  /// LEGACY COMPATIBILITY ONLY — always empty (`hasRecommendation == false`)
  /// on the active backend. Not the SPEC-016 Decision Layer; see
  /// [nextBestAction].
  final Recommendation recommendation;

  /// SPEC-016A: the canonical, cross-domain Next Best Action — `null` when
  /// no candidate clears its own eligibility bar. This is NOT the same as
  /// `dayState == 'DAY_COMPLETE'`: a `null` action can occur on a day that
  /// is still very much in progress (see `NextBestActionCard`'s empty
  /// state, which keeps the two meanings visually distinct).
  final NextBestAction? nextBestAction;

  /// SPEC-025B: at most two runner-up candidates from the SAME backend
  /// ranking pass [nextBestAction] came from — never client-reranked, never
  /// rendered as a list. See `TodayController.replacePrimaryWithAlternative`
  /// for the ONE place this is consumed (the "Andere Idee" affordance).
  final List<NextBestAction> alternatives;
  final List<StatusTileData> tiles;
  final MacroSummary macros;
  final List<MealPlanItem> plan;

  /// The planned meal Today should lead with; `null` when nothing is
  /// pending or a no-cooking/away context is active.
  final TodayPlannedFocus? plannedFocus;

  bool get dayComplete => dayState == 'DAY_COMPLETE';

  factory TodayResponse.fromJson(Map<String, dynamic> json) => TodayResponse(
        workspaceId: json['workspace_id'] as String? ?? '',
        date: DateTime.parse(json['date'] as String),
        dayState: json['day_state'] as String? ?? '',
        recommendation: Recommendation.fromJson(
            json['recommendation'] as Map<String, dynamic>? ?? const {}),
        nextBestAction: NextBestAction.fromJson(
            json['next_best_action'] as Map<String, dynamic>?),
        alternatives: (json['alternatives'] as List<dynamic>? ?? const [])
            .map((a) => NextBestAction.fromJson(a as Map<String, dynamic>))
            .whereType<NextBestAction>()
            .toList(),
        tiles: (json['tiles'] as List<dynamic>? ?? const [])
            .map((t) => StatusTileData.fromJson(t as Map<String, dynamic>))
            .toList(),
        macros: MacroSummary.fromJson(
            json['macros'] as Map<String, dynamic>? ?? const {}),
        plan: (json['plan'] as List<dynamic>? ?? const [])
            .map((p) => MealPlanItem.fromJson(p as Map<String, dynamic>))
            .toList(),
        plannedFocus: json['planned_focus'] is Map<String, dynamic>
            ? TodayPlannedFocus.fromJson(
                json['planned_focus'] as Map<String, dynamic>)
            : null,
      );

  Map<String, dynamic> toJson() => {
        'workspace_id': workspaceId,
        'date': date.toIso8601String().split('T').first,
        'day_state': dayState,
        'recommendation': recommendation.toJson(),
        'tiles': tiles.map((t) => t.toJson()).toList(),
        'macros': macros.toJson(),
        'plan': plan.map((p) => p.toJson()).toList(),
      };
}

/// Mirrors `Deduction` — one FIFO inventory deduction of the Magic Tap.
class Deduction {
  const Deduction({
    required this.key,
    required this.requested,
    required this.deducted,
  });

  final String key;
  final double requested;
  final double deducted;

  factory Deduction.fromJson(Map<String, dynamic> json) => Deduction(
        key: json['key'] as String? ?? '',
        requested: _asDouble(json['requested']),
        deducted: _asDouble(json['deducted']),
      );

  Map<String, dynamic> toJson() =>
      {'key': key, 'requested': requested, 'deducted': deducted};
}

/// Mirrors `MagicTapResult` — response of `POST /meals/{ws}/{plan_id}/done`.
class MagicTapResult {
  const MagicTapResult({
    required this.planId,
    required this.status,
    required this.loggedKcal,
    required this.deductions,
  });

  // `MealPlanItem.id` (and therefore `plan_id`) is a UUID string
  // everywhere else in this file (see `MealPlanItem.id`) — this was
  // previously (incorrectly) typed `int` via `_asInt`, which would have
  // thrown parsing any real UUID `plan_id`. Never actually exercised in
  // production before SPEC-016B, since the only prior caller of Mark Done
  // was gated behind the always-null legacy `Recommendation.planId`.
  final String planId;
  final String status;
  final double loggedKcal;
  final List<Deduction> deductions;

  factory MagicTapResult.fromJson(Map<String, dynamic> json) => MagicTapResult(
        planId: json['plan_id'] as String? ?? '',
        status: json['status'] as String? ?? '',
        loggedKcal: _asDouble(json['logged_kcal']),
        deductions: (json['deductions'] as List<dynamic>? ?? const [])
            .map((d) => Deduction.fromJson(d as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'plan_id': planId,
        'status': status,
        'logged_kcal': loggedKcal,
        'deductions': deductions.map((d) => d.toJson()).toList(),
      };
}

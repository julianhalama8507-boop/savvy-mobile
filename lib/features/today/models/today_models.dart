/// Dart models mirroring the backend Pydantic schemas in
/// `savvy/api/v1/schemas.py` for the Today (North Star) domain:
/// `TodayOut`, `RecommendationOut`, `RecipeOut`, `MealPlanOut`,
/// `MacroSummary`, `StatusTile`, `MagicTapResult`, `Deduction`.
library;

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

/// Mirrors `MealPlanOut`.
class MealPlanItem {
  const MealPlanItem({
    required this.id,
    required this.date,
    required this.slot,
    required this.recipeId,
    required this.status,
    required this.plannedKcal,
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

  bool get isPending => status == 'pending';
  bool get isDone => status == 'done';

  factory MealPlanItem.fromJson(Map<String, dynamic> json) => MealPlanItem(
        id: json['id'] as String? ?? '',
        date: DateTime.parse(json['date'] as String),
        slot: json['slot'] as String? ?? '',
        recipeId: json['recipe_id'] as String?,
        status: json['status'] as String? ?? '',
        plannedKcal: _asInt(json['planned_kcal']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String().split('T').first,
        'slot': slot,
        'recipe_id': recipeId,
        'status': status,
        'planned_kcal': plannedKcal,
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
    required this.tiles,
    required this.macros,
    required this.plan,
  });

  final String workspaceId;
  final DateTime date;

  /// e.g. `LUNCH_PENDING` or `DAY_COMPLETE`.
  final String dayState;
  final Recommendation recommendation;
  final List<StatusTileData> tiles;
  final MacroSummary macros;
  final List<MealPlanItem> plan;

  bool get dayComplete => dayState == 'DAY_COMPLETE';

  factory TodayResponse.fromJson(Map<String, dynamic> json) => TodayResponse(
        workspaceId: json['workspace_id'] as String? ?? '',
        date: DateTime.parse(json['date'] as String),
        dayState: json['day_state'] as String? ?? '',
        recommendation: Recommendation.fromJson(
            json['recommendation'] as Map<String, dynamic>? ?? const {}),
        tiles: (json['tiles'] as List<dynamic>? ?? const [])
            .map((t) => StatusTileData.fromJson(t as Map<String, dynamic>))
            .toList(),
        macros: MacroSummary.fromJson(
            json['macros'] as Map<String, dynamic>? ?? const {}),
        plan: (json['plan'] as List<dynamic>? ?? const [])
            .map((p) => MealPlanItem.fromJson(p as Map<String, dynamic>))
            .toList(),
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

  final int planId;
  final String status;
  final double loggedKcal;
  final List<Deduction> deductions;

  factory MagicTapResult.fromJson(Map<String, dynamic> json) => MagicTapResult(
        planId: _asInt(json['plan_id']),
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

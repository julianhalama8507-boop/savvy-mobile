/// Dart models for the meal-planning domain (`savvy/domain/meals/`).
///
/// POL-57 P0E — the Weekly Planner. Reuses the existing, canonical
/// `MealPlanItem` contract end to end; there is no separate "weekly plan"
/// persistence anywhere, backend or mobile.
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 1 : (v as num).toInt();

/// Mirrors `MealPlanItemOut`.
class MealPlanItem {
  const MealPlanItem({
    required this.id,
    required this.date,
    required this.slot,
    required this.name,
    this.recipeId,
    required this.servings,
    required this.status,
    required this.plannedKcal,
  });

  final String id;
  final DateTime date;
  final String slot;
  final String name;
  final String? recipeId;
  final int servings;
  final String status;
  final double plannedKcal;

  factory MealPlanItem.fromJson(Map<String, dynamic> json) => MealPlanItem(
        id: json['id'] as String? ?? '',
        date: DateTime.parse(json['date'] as String),
        slot: json['slot'] as String? ?? '',
        name: json['name'] as String? ?? '',
        recipeId: json['recipe_id'] as String?,
        servings: _asInt(json['servings']),
        status: json['status'] as String? ?? 'pending',
        plannedKcal: _asDouble(json['planned_kcal']),
      );
}

/// Mirrors `WeeklyPlanConflict` — a (date, slot) the planner skipped
/// because a meal was already planned there.
class WeeklyPlanConflict {
  const WeeklyPlanConflict({required this.date, required this.slot});

  final DateTime date;
  final String slot;

  factory WeeklyPlanConflict.fromJson(Map<String, dynamic> json) =>
      WeeklyPlanConflict(
        date: DateTime.parse(json['date'] as String),
        slot: json['slot'] as String? ?? '',
      );
}

/// Mirrors `WeeklyPlanOut` — the response of
/// `POST /meals/{workspace_id}/weekly-plan`.
class WeeklyPlanResult {
  const WeeklyPlanResult({
    required this.created,
    required this.conflicts,
    required this.recipeIdsUsed,
  });

  final List<MealPlanItem> created;
  final List<WeeklyPlanConflict> conflicts;
  final List<String> recipeIdsUsed;

  factory WeeklyPlanResult.fromJson(Map<String, dynamic> json) =>
      WeeklyPlanResult(
        created: (json['created'] as List<dynamic>? ?? const [])
            .map((i) => MealPlanItem.fromJson(i as Map<String, dynamic>))
            .toList(),
        conflicts: (json['conflicts'] as List<dynamic>? ?? const [])
            .map((c) => WeeklyPlanConflict.fromJson(c as Map<String, dynamic>))
            .toList(),
        recipeIdsUsed: (json['recipe_ids_used'] as List<dynamic>? ?? const [])
            .map((r) => r as String)
            .toList(),
      );
}

/// The two first-use modes the Weekly Planner's mode question offers.
enum WeeklyPlanMode {
  fresh('fresh', 'Frisch kochen', '5 verschiedene Rezepte, eins pro Tag.'),
  mealPrep('meal_prep', 'Meal Prep',
      '3 Rezepte, doppelt gekocht für Mittag & Abend.');

  const WeeklyPlanMode(this.apiValue, this.label, this.description);

  final String apiValue;
  final String label;
  final String description;
}

/// The same closed none/vegetarian/vegan vocabulary the Recipe catalog and
/// backend planner use — never a free-text allergy claim.
enum WeeklyPlanDietary {
  none('none', 'Keine Einschränkung'),
  vegetarian('vegetarian', 'Vegetarisch'),
  vegan('vegan', 'Vegan');

  const WeeklyPlanDietary(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

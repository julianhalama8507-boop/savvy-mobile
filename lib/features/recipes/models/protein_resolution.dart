import '../../onboarding/models/onboarding_models.dart' show DietaryPreference;
import '../../today/models/today_models.dart' show MealPlanItem;
import 'recipe_models.dart';

/// Below this share of the remaining gap a meal "would barely help" and is
/// not offered as THE concrete answer to a protein gap.
const double kProteinGapMinCoverage = 0.25;

/// Above this multiple of the remaining gap a meal is an absurd overshoot
/// for THIS gap and is not offered as the concrete answer.
const double kProteinGapMaxOvershoot = 2.0;

/// Where a concrete protein-resolution candidate comes from, in strict
/// priority order: what the user already planned for today, then their own
/// saved recipes, then the first-party starter catalog.
enum ProteinCandidateSource { plannedToday, saved, starter }

/// One concrete, real option for closing a protein gap. [proteinG]/[kcal]
/// are the REAL nutrition of what would be eaten (a saved/starter recipe's
/// per-serving snapshot, or the planned meal's scaled snapshot) — a
/// candidate whose protein is unknown never exists.
class ProteinCandidate {
  const ProteinCandidate({
    required this.source,
    required this.id,
    required this.name,
    required this.proteinG,
    required this.kcal,
    this.recipe,
    this.starter,
    this.planned,
    this.servings = 1,
  });

  final ProteinCandidateSource source;

  /// Stable identity used only as the last tie-breaker: the recipe id, the
  /// starter catalog key, or the planned meal's id.
  final String id;
  final String name;
  final double proteinG;
  final double kcal;
  final Recipe? recipe;
  final StarterRecipe? starter;
  final MealPlanItem? planned;

  /// Servings [proteinG]/[kcal] are for (1 for a recipe/starter — the
  /// per-serving snapshot; the planned servings for a planned meal).
  final int servings;
}

class ProteinResolution {
  const ProteinResolution({this.best, this.alternatives = const []});

  /// THE one concrete recommendation, or `null` when nothing real fits.
  final ProteinCandidate? best;

  /// Further suitable options, already ordered (at most [maxAlternatives]).
  final List<ProteinCandidate> alternatives;

  static const int maxAlternatives = 3;
}

/// Deterministically picks concrete meals for a protein gap from REAL
/// nutrition snapshots only.
///
/// Rules (no weighted score, no invented heuristic beyond two named bounds):
///  1. Only candidates with a complete, known nutrition snapshot exist. A
///     recipe with unknown protein is never ranked.
///  2. Diet is a hard filter: under a vegetarian/vegan preference only
///     recipes explicitly tagged compatible qualify — an unclassified
///     (`null`) tag is unknown, never assumed compatible.
///  3. A candidate is *suitable* when its protein covers at least
///     [kProteinGapMinCoverage] of the gap without exceeding
///     [kProteinGapMaxOvershoot] times it.
///  4. Sources are tried strictly in order — planned today, saved recipes,
///     starter catalog. Within a source: smallest distance between the
///     candidate's protein and the gap first; then (only when the day's
///     canonical remaining kcal is known) meals that fit inside it; then
///     name; then id — a total, stable order.
///
/// [remainingKcal] is the canonical `macros.remaining` already computed by
/// the backend — never recalculated here.
ProteinResolution resolveProteinGap({
  required double remainingProteinG,
  double? remainingKcal,
  required List<Recipe> saved,
  required List<StarterRecipe> starters,
  List<MealPlanItem> plannedToday = const [],
  DietaryPreference? dietary,
}) {
  if (remainingProteinG <= 0) return const ProteinResolution();

  bool dietAllows(String? tag) => switch (dietary) {
    DietaryPreference.vegan => tag == 'vegan',
    DietaryPreference.vegetarian => tag == 'vegetarian' || tag == 'vegan',
    _ => true,
  };

  bool suitable(ProteinCandidate c) =>
      c.proteinG >= remainingProteinG * kProteinGapMinCoverage &&
      c.proteinG <= remainingProteinG * kProteinGapMaxOvershoot;

  int compare(ProteinCandidate a, ProteinCandidate b) {
    final byDistance = (a.proteinG - remainingProteinG).abs().compareTo(
      (b.proteinG - remainingProteinG).abs(),
    );
    if (byDistance != 0) return byDistance;
    if (remainingKcal != null) {
      final aMiss = a.kcal <= remainingKcal ? 0 : 1;
      final bMiss = b.kcal <= remainingKcal ? 0 : 1;
      if (aMiss != bMiss) return aMiss.compareTo(bMiss);
    }
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) return byName;
    return a.id.compareTo(b.id);
  }

  final savedCandidates = <ProteinCandidate>[
    for (final r in saved)
      if (r.hasNutrition && r.defaultProteinG! > 0 && dietAllows(r.dietaryTag))
        ProteinCandidate(
          source: ProteinCandidateSource.saved,
          id: r.id,
          name: r.name,
          proteinG: r.defaultProteinG!,
          kcal: r.defaultKcal!,
          recipe: r,
        ),
  ];

  final plannedCandidates = <ProteinCandidate>[];
  for (final item in plannedToday) {
    if (!item.isPending || item.recipeId == null) continue;
    final recipe = saved.where((r) => r.id == item.recipeId).firstOrNull;
    if (recipe == null ||
        !recipe.hasNutrition ||
        recipe.defaultProteinG! <= 0 ||
        recipe.defaultKcal! <= 0 ||
        !dietAllows(recipe.dietaryTag)) {
      continue;
    }
    // The backend stores planned kcal as per-serving kcal x servings, so
    // the planned servings are recoverable exactly — but only trusted when
    // that division lands on a whole number, never rounded into a guess.
    final ratio = item.plannedKcal / recipe.defaultKcal!;
    final servings = ratio.round();
    if (servings < 1 || (ratio - servings).abs() > 0.05) continue;
    plannedCandidates.add(
      ProteinCandidate(
        source: ProteinCandidateSource.plannedToday,
        id: item.id,
        name: recipe.name,
        proteinG: recipe.defaultProteinG! * servings,
        kcal: recipe.defaultKcal! * servings,
        recipe: recipe,
        planned: item,
        servings: servings,
      ),
    );
  }

  final starterCandidates = <ProteinCandidate>[
    for (final s in starters)
      if (s.defaultProteinG > 0 && dietAllows(s.dietaryTag))
        ProteinCandidate(
          source: ProteinCandidateSource.starter,
          id: s.key,
          name: s.name,
          proteinG: s.defaultProteinG,
          kcal: s.defaultKcal,
          starter: s,
        ),
  ];

  final ordered = <ProteinCandidate>[
    for (final source in [
      plannedCandidates,
      savedCandidates,
      starterCandidates,
    ])
      ...(source.where(suitable).toList()..sort(compare)),
  ];
  if (ordered.isEmpty) return const ProteinResolution();
  return ProteinResolution(
    best: ordered.first,
    alternatives:
        ordered.skip(1).take(ProteinResolution.maxAlternatives).toList(),
  );
}

/// Everything the Recipes screen needs to open in "protein gap" mode. Built
/// by the Today card from what the backend already decided — the gap comes
/// straight from the `nutrition_gap` candidate's `remaining_protein_g` fact,
/// never recalculated on the client.
class ProteinGapContext {
  const ProteinGapContext({
    required this.remainingProteinG,
    this.remainingKcal,
    this.plannedToday = const [],
    this.cookingBlocked = false,
  });

  final double remainingProteinG;

  /// The day's canonical remaining kcal (`macros.remaining`), when a real
  /// baseline exists — used only as a tie-breaker, never recalculated.
  final double? remainingKcal;

  /// Today's plan, so an already-planned pending meal can be recognized.
  final List<MealPlanItem> plannedToday;

  /// "Kein Kochen" or "Unterwegs" is active on Today: the resolution must
  /// not tell the user to cook.
  final bool cookingBlocked;
}

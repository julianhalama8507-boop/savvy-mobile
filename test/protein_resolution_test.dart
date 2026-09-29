import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart'
    show DietaryPreference;
import 'package:savvy/features/recipes/models/protein_resolution.dart';
import 'package:savvy/features/today/models/today_models.dart'
    show MealPlanItem;

import 'support/fake_recipes.dart';

/// Deterministic protein-gap resolution over REAL nutrition snapshots.
void main() {
  MealPlanItem planned({
    required String id,
    required String recipeId,
    required int kcal,
    String status = 'pending',
  }) => MealPlanItem(
    id: id,
    date: DateTime(2026, 9, 29),
    slot: 'dinner',
    recipeId: recipeId,
    status: status,
    plannedKcal: kcal,
  );

  group('eligibility — only real nutrition', () {
    test('a saved recipe with unknown nutrition is never ranked', () {
      final unknown = testRecipe(id: 'u', name: 'Mystery');
      final known = testRecipe(id: 'k', name: 'Known', kcal: 400, protein: 30);

      final result = resolveProteinGap(
        remainingProteinG: 30,
        saved: [unknown, known],
        starters: const [],
      );

      expect(result.best!.id, 'k');
      expect(result.alternatives, isEmpty);
    });

    test('a recipe with a nutrition snapshot of 0 g protein is not a '
        'protein answer', () {
      final zero = testRecipe(id: 'z', name: 'Wasser', kcal: 10, protein: 0);

      final result = resolveProteinGap(
        remainingProteinG: 30,
        saved: [zero],
        starters: const [],
      );

      expect(result.best, isNull);
    });

    test('no gap (<= 0) resolves nothing', () {
      final r = testRecipe(id: 'k', name: 'Known', kcal: 400, protein: 30);
      expect(
        resolveProteinGap(
          remainingProteinG: 0,
          saved: [r],
          starters: const [],
        ).best,
        isNull,
      );
    });

    test('nothing at all → no best, no alternatives (caller shows '
        'search/planner)', () {
      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: const [],
        starters: const [],
      );

      expect(result.best, isNull);
      expect(result.alternatives, isEmpty);
    });
  });

  group('suitability bounds', () {
    test('a meal covering under 25% of the gap would barely help → not '
        'offered', () {
      final tiny = testRecipe(id: 't', name: 'Tiny', kcal: 100, protein: 9);

      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: [tiny],
        starters: const [],
      );

      expect(result.best, isNull);
    });

    test('exactly 25% of the gap still counts', () {
      final edge = testRecipe(id: 'e', name: 'Edge', kcal: 100, protein: 10);

      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: [edge],
        starters: const [],
      );

      expect(result.best!.id, 'e');
    });

    test('an absurd overshoot (> 2x the gap) is not offered', () {
      final huge = testRecipe(id: 'h', name: 'Huge', kcal: 900, protein: 90);

      final result = resolveProteinGap(
        remainingProteinG: 30,
        saved: [huge],
        starters: const [],
      );

      expect(result.best, isNull);
    });
  });

  group('deterministic ordering', () {
    test('within a source, the candidate closest to the gap wins', () {
      final a = testRecipe(id: 'a', name: 'A', kcal: 300, protein: 20);
      final b = testRecipe(id: 'b', name: 'B', kcal: 500, protein: 33);
      final c = testRecipe(id: 'c', name: 'C', kcal: 600, protein: 50);

      final result = resolveProteinGap(
        remainingProteinG: 35,
        saved: [a, c, b],
        starters: const [],
      );

      expect(result.best!.id, 'b');
      expect(result.alternatives.map((e) => e.id), ['a', 'c']);
    });

    test('the result does not depend on input order', () {
      final recipes = [
        testRecipe(id: 'a', name: 'A', kcal: 300, protein: 20),
        testRecipe(id: 'b', name: 'B', kcal: 500, protein: 33),
        testRecipe(id: 'c', name: 'C', kcal: 600, protein: 50),
      ];

      final forward = resolveProteinGap(
        remainingProteinG: 35,
        saved: recipes,
        starters: const [],
      );
      final backward = resolveProteinGap(
        remainingProteinG: 35,
        saved: recipes.reversed.toList(),
        starters: const [],
      );

      expect(forward.best!.id, backward.best!.id);
      expect(
        forward.alternatives.map((e) => e.id),
        backward.alternatives.map((e) => e.id),
      );
    });

    test('equal distance: a meal that fits the remaining kcal wins', () {
      // Both are 5 g from a 35 g gap (30 and 40).
      final heavy = testRecipe(
        id: 'heavy',
        name: 'A-Heavy',
        kcal: 900,
        protein: 40,
      );
      final light = testRecipe(
        id: 'light',
        name: 'Z-Light',
        kcal: 350,
        protein: 30,
      );

      final result = resolveProteinGap(
        remainingProteinG: 35,
        remainingKcal: 500,
        saved: [heavy, light],
        starters: const [],
      );

      expect(result.best!.id, 'light');
    });

    test(
      'equal distance and no known remaining kcal: name decides, then id',
      () {
        final b = testRecipe(id: '2', name: 'Bowl', kcal: 400, protein: 30);
        final a = testRecipe(id: '9', name: 'Auflauf', kcal: 400, protein: 40);
        final a2 = testRecipe(id: '1', name: 'Auflauf', kcal: 400, protein: 30);

        final result = resolveProteinGap(
          remainingProteinG: 35,
          saved: [b, a, a2],
          starters: const [],
        );

        // All three are 5 g from the gap → name decides (Auflauf < Bowl),
        // then id as a string ('1' < '9').
        expect(result.best!.name, 'Auflauf');
        expect(result.best!.id, '1');
      },
    );

    test('at most three alternatives are returned', () {
      final recipes = [
        for (var i = 0; i < 6; i++)
          testRecipe(id: 'r$i', name: 'R$i', kcal: 400, protein: 30.0 + i),
      ];

      final result = resolveProteinGap(
        remainingProteinG: 32,
        saved: recipes,
        starters: const [],
      );

      expect(result.alternatives.length, ProteinResolution.maxAlternatives);
    });
  });

  group('source priority', () {
    test(
      'a suitable saved recipe is preferred over a closer starter entry',
      () {
        final saved = testRecipe(
          id: 's',
          name: 'Mein Bowl',
          kcal: 400,
          protein: 25,
        );
        final starter = testStarter(key: 'st', name: 'Perfekt', protein: 40);

        final result = resolveProteinGap(
          remainingProteinG: 40,
          saved: [saved],
          starters: [starter],
        );

        expect(result.best!.source, ProteinCandidateSource.saved);
        expect(result.best!.id, 's');
        expect(
          result.alternatives.single.source,
          ProteinCandidateSource.starter,
        );
      },
    );

    test('no suitable saved recipe → the strongest starter option', () {
      final weakSaved = testRecipe(
        id: 's',
        name: 'Salat',
        kcal: 100,
        protein: 3,
      );
      final starters = [
        testStarter(key: 'a', name: 'Okay', protein: 22),
        testStarter(key: 'b', name: 'Beste', protein: 38),
      ];

      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: [weakSaved],
        starters: starters,
      );

      expect(result.best!.source, ProteinCandidateSource.starter);
      expect(result.best!.starter!.key, 'b');
    });

    test('a starter entry is a candidate with its catalog nutrition, never '
        'auto-imported', () {
      final result = resolveProteinGap(
        remainingProteinG: 30,
        saved: const [],
        starters: [testStarter(key: 'a', name: 'Bowl', protein: 30, kcal: 420)],
      );

      expect(result.best!.starter, isNotNull);
      expect(
        result.best!.recipe,
        isNull,
        reason: 'nothing has been imported/persisted',
      );
      expect(result.best!.proteinG, 30);
      expect(result.best!.kcal, 420);
    });

    test('a pending planned meal for today wins over saved and starter', () {
      final saved = testRecipe(
        id: 'r1',
        name: 'Geplantes',
        kcal: 400,
        protein: 32,
      );
      final other = testRecipe(
        id: 'r2',
        name: 'Anderes',
        kcal: 400,
        protein: 35,
      );

      final result = resolveProteinGap(
        remainingProteinG: 35,
        saved: [saved, other],
        starters: [testStarter(key: 'a', name: 'Starter', protein: 35)],
        plannedToday: [planned(id: 'p1', recipeId: 'r1', kcal: 400)],
      );

      expect(result.best!.source, ProteinCandidateSource.plannedToday);
      expect(result.best!.id, 'p1');
      expect(result.best!.name, 'Geplantes');
    });

    test('planned servings scale the real nutrition (2 servings = 2x)', () {
      final saved = testRecipe(
        id: 'r1',
        name: 'Geplantes',
        kcal: 400,
        protein: 20,
      );

      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: [saved],
        starters: const [],
        plannedToday: [planned(id: 'p1', recipeId: 'r1', kcal: 800)],
      );

      expect(result.best!.source, ProteinCandidateSource.plannedToday);
      expect(result.best!.servings, 2);
      expect(result.best!.proteinG, 40);
    });

    test('already-eaten, unlinked, unknown-nutrition and ambiguous planned '
        'meals are ignored', () {
      final saved = testRecipe(
        id: 'r1',
        name: 'Geplantes',
        kcal: 400,
        protein: 30,
      );
      final unknown = testRecipe(id: 'r2', name: 'Unbekannt');

      final result = resolveProteinGap(
        remainingProteinG: 30,
        saved: [saved, unknown],
        starters: const [],
        plannedToday: [
          planned(id: 'done', recipeId: 'r1', kcal: 400, status: 'done'),
          planned(id: 'nolink', recipeId: 'gone', kcal: 400),
          planned(id: 'unk', recipeId: 'r2', kcal: 400),
          // 550 / 400 = 1.375 servings — not a whole number: unknown.
          planned(id: 'odd', recipeId: 'r1', kcal: 550),
        ],
      );

      // No planned candidate survives; the saved recipe itself is used.
      expect(result.best!.source, ProteinCandidateSource.saved);
    });
  });

  group('diet is a hard filter', () {
    final meat = testRecipe(
      id: 'm',
      name: 'Hähnchen',
      kcal: 450,
      protein: 45,
    ); // no tag
    final veg = testRecipe(
      id: 'v',
      name: 'Quark-Bowl',
      kcal: 350,
      protein: 35,
      dietaryTag: 'vegetarian',
    );
    final vegan = testRecipe(
      id: 'n',
      name: 'Tofu-Pfanne',
      kcal: 380,
      protein: 30,
      dietaryTag: 'vegan',
    );

    test('vegan: only explicitly vegan recipes qualify', () {
      final result = resolveProteinGap(
        remainingProteinG: 45,
        saved: [meat, veg, vegan],
        starters: const [],
        dietary: DietaryPreference.vegan,
      );

      expect(result.best!.id, 'n');
      expect(result.alternatives, isEmpty);
    });

    test('vegetarian: vegetarian and vegan qualify; unclassified does not', () {
      final result = resolveProteinGap(
        remainingProteinG: 45,
        saved: [meat, veg, vegan],
        starters: const [],
        dietary: DietaryPreference.vegetarian,
      );

      expect(result.best!.id, 'v');
      expect(result.alternatives.map((e) => e.id), ['n']);
    });

    test('no restriction / unknown preference: everything qualifies', () {
      for (final preference in [DietaryPreference.none, null]) {
        final result = resolveProteinGap(
          remainingProteinG: 45,
          saved: [meat, veg, vegan],
          starters: const [],
          dietary: preference,
        );
        expect(result.best!.id, 'm');
      }
    });

    test('the diet filter applies to starter entries too', () {
      final result = resolveProteinGap(
        remainingProteinG: 40,
        saved: const [],
        starters: [
          testStarter(key: 'a', name: 'Fleisch', protein: 40),
          testStarter(
            key: 'b',
            name: 'Veggie',
            protein: 30,
            dietaryTag: 'vegetarian',
          ),
        ],
        dietary: DietaryPreference.vegetarian,
      );

      expect(result.best!.starter!.key, 'b');
    });
  });
}

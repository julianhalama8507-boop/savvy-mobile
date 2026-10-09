import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/profile/models/profile_models.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/data/starter_catalog_cache.dart';
import 'package:savvy/features/recipes/models/protein_resolution.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';
import 'package:savvy/features/today/models/today_models.dart'
    show MealPlanItem;

import 'support/fake_recipes.dart';
import 'support/nested_overrides.dart';
import 'support/route_log.dart';

class _FakeProfileController extends ProfileController {
  _FakeProfileController({this.preference, this.fail = false});

  final DietaryPreference? preference;
  final bool fail;

  @override
  Future<ProfileState> build() async {
    if (fail) throw StateError('profile offline');
    return ProfileState(
      user: const AuthUser(id: 1, email: 't@example.com', displayName: 'T'),
      bodyProfile: null,
      dietaryProfile:
          preference == null
              ? null
              : DietaryProfile(
                dietaryPreference: preference,
                restrictions: const [],
                updatedAt: '2026-09-29T00:00:00Z',
              ),
      nutritionBaseline: null,
    );
  }
}

/// The Recipes screen in protein-gap mode: one concrete, deterministic,
/// real-nutrition answer — never auto-imported, never auto-planned.
void main() {
  late FakeRecipesRepository repo;
  late ProviderContainer container;

  // Saved: a great fit (34 g), a partial fit (22 g), a recipe whose
  // nutrition is unknown, and one far too small to matter (4 g).
  List<dynamic> savedFixture() => [
    testRecipe(
      id: 's-fit',
      name: 'Skyr-Bowl',
      ingredients: const [('Skyr', 300, 'g')],
      kcal: 380,
      protein: 34,
    ),
    testRecipe(
      id: 's-part',
      name: 'Omelett',
      ingredients: const [('Eier', 3, 'Stk')],
      kcal: 300,
      protein: 22,
    ),
    testRecipe(
      id: 's-unknown',
      name: 'Aaa-Geheimrezept',
      ingredients: const [('Mehl', 100, 'g')],
    ),
    testRecipe(
      id: 's-tiny',
      name: 'Salat',
      ingredients: const [('Salat', 100, 'g')],
      kcal: 60,
      protein: 4,
    ),
  ];

  final routeLog = RouteLog();

  Future<void> pumpGap(
    WidgetTester tester, {
    double gap = 36,
    double? remainingKcal,
    bool cookingBlocked = false,
    List<MealPlanItem> plannedToday = const [],
    DietaryPreference? preference,
    bool profileFails = false,
  }) async {
    container = ProviderContainer(
      overrides: [
        ...nestedScreenOverrides(kitchen: false, includeToday: true),
        recipesRepositoryProvider.overrideWithValue(repo),
        starterCatalogCacheProvider.overrideWithValue(InMemoryStarterCatalogCache()),
        activeWorkspaceIdProvider.overrideWithValue('ws-recipes-test'),
        profileControllerProvider.overrideWith(
          () => _FakeProfileController(
            preference: preference,
            fail: profileFails,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorObservers: [routeLog],
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed:
                          () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder:
                                  (_) => RecipesScreen(
                                    proteinGap: ProteinGapContext(
                                      remainingProteinG: gap,
                                      remainingKcal: remainingKcal,
                                      plannedToday: plannedToday,
                                      cookingBlocked: cookingBlocked,
                                    ),
                                  ),
                            ),
                          ),
                      child: const Text('open'),
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder byKey(String key) => find.byKey(ValueKey(key));

  setUp(() {
    repo = FakeRecipesRepository(
      recipes: [for (final r in savedFixture()) r as dynamic].cast(),
      catalog: [
        testStarter(
          key: 'huhn',
          name: 'Hähnchen-Reis-Pfanne',
          protein: 42,
          kcal: 520,
        ),
        testStarter(
          key: 'tofu',
          name: 'Tofu-Curry',
          dietaryTag: 'vegan',
          protein: 30,
          kcal: 430,
        ),
      ],
    );
  });

  group('the panel', () {
    testWidgets('states how much protein is still open', (tester) async {
      await pumpGap(tester, gap: 58.4);

      expect(find.text('Noch etwa 58 g Protein offen'), findsOneWidget);
    });

    testWidgets('surfaces ONE concrete best recipe, chosen from real '
        'nutrition, with alternatives below', (tester) async {
      await pumpGap(tester); // gap 36

      final best = byKey('protein-gap-best');
      expect(best, findsOneWidget);
      // 34 g is closest to 36 g among saved recipes.
      expect(
        find.descendant(of: best, matching: find.text('Skyr-Bowl')),
        findsOneWidget,
      );
      expect(find.text('BESTE PASSUNG'), findsOneWidget);
      expect(
        find.textContaining('34 g Protein · 380 kcal · pro Portion'),
        findsOneWidget,
      );
      expect(find.text('Aus deinen Rezepten'), findsWidgets);
      expect(find.text('ALTERNATIVEN'), findsOneWidget);
      expect(byKey('protein-gap-alt-saved-s-part'), findsOneWidget);
    });

    testWidgets('a recipe with unknown nutrition is never offered as the '
        'protein answer (it only appears in the plain list)', (tester) async {
      await pumpGap(tester);

      expect(
        find.descendant(
          of: byKey('protein-gap-panel'),
          matching: find.text('Aaa-Geheimrezept'),
        ),
        findsNothing,
      );
      // ...but it is still in "Meine Rezepte" (scroll down to it).
      await tester.dragUntilVisible(
        find.text('Aaa-Geheimrezept'),
        find.byType(ListView).first,
        const Offset(0, -300),
      );
      expect(find.text('Aaa-Geheimrezept'), findsOneWidget);
    });

    testWidgets('a recipe that would barely help is not offered either', (
      tester,
    ) async {
      await pumpGap(tester);

      expect(
        find.descendant(
          of: byKey('protein-gap-panel'),
          matching: find.text('Salat'),
        ),
        findsNothing,
      );
    });

    testWidgets('the best saved recipe is preferred even when a starter '
        'entry is a closer numeric fit', (tester) async {
      repo.catalog.add(
        testStarter(key: 'exact', name: 'Exakt-36', protein: 36, kcal: 400),
      );
      await pumpGap(tester); // gap 36; starter is exactly 36

      expect(
        find.descendant(
          of: byKey('protein-gap-best'),
          matching: find.text('Skyr-Bowl'),
        ),
        findsOneWidget,
      );
    });
  });

  group(
    'actions stay explicit — nothing is imported or planned for the user',
    () {
      testWidgets('showing the panel imports and plans nothing', (
        tester,
      ) async {
        await pumpGap(tester);

        expect(repo.importedKeys, isEmpty);
        expect(repo.plannedMeals, isEmpty);
        expect(repo.createCalls, isEmpty);
      });

      testWidgets('a saved best recipe: "Für Mahlzeit einplanen" opens the '
          'plan sheet but plans nothing until "Einplanen"', (tester) async {
        await pumpGap(tester);

        await tester.tap(
          find.descendant(
            of: byKey('protein-gap-best'),
            matching: find.text('Für Mahlzeit einplanen'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('"Skyr-Bowl" einplanen'), findsOneWidget);
        expect(repo.plannedMeals, isEmpty);
      });

      testWidgets('no suitable saved recipe → the strongest starter entry, '
          'offered as "Übernehmen & einplanen"', (tester) async {
        repo.recipes
          ..clear()
          ..add(testRecipe(id: 's-tiny', name: 'Salat', kcal: 60, protein: 4));
        await pumpGap(tester, gap: 40);

        final best = byKey('protein-gap-best');
        expect(
          find.descendant(
            of: best,
            matching: find.text('Hähnchen-Reis-Pfanne'),
          ),
          findsOneWidget,
        );
        expect(find.text('Aus dem Rezept-Katalog'), findsWidgets);
        expect(
          find.descendant(
            of: best,
            matching: find.text('Übernehmen & einplanen'),
          ),
          findsOneWidget,
        );
        expect(repo.importedKeys, isEmpty, reason: 'no auto-import');
      });

      testWidgets('"Übernehmen & einplanen" imports exactly that entry and '
          'then opens the plan sheet — still no auto-plan', (tester) async {
        repo.recipes.clear();
        await pumpGap(tester, gap: 40);

        await tester.tap(find.text('Übernehmen & einplanen').first);
        await tester.pumpAndSettle();

        expect(repo.importedKeys, ['huhn']);
        expect(find.text('"Hähnchen-Reis-Pfanne" einplanen'), findsOneWidget);
        expect(
          repo.plannedMeals,
          isEmpty,
          reason: 'planning needs its own tap',
        );
      });
    },
  );

  group('no suitable meal', () {
    testWidgets('says so honestly and still offers Woche planen + search', (
      tester,
    ) async {
      repo
        ..recipes.clear()
        ..catalog.clear();
      await pumpGap(tester);

      expect(byKey('protein-gap-none'), findsOneWidget);
      expect(byKey('protein-gap-best'), findsNothing);
      expect(byKey('protein-gap-plan-week'), findsOneWidget);
      expect(byKey('recipes-search-field'), findsOneWidget);
    });

    testWidgets('"Woche planen" opens the existing Weekly Planner', (
      tester,
    ) async {
      await pumpGap(tester);

      await tester.ensureVisible(byKey('protein-gap-plan-week'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('protein-gap-plan-week'));
      await tester.pumpAndSettle();

      expect(find.text('Wochenplan'), findsOneWidget);
    });
  });

  group('diet is respected (no meat for a vegetarian)', () {
    testWidgets('vegan preference: only vegan recipes are offered', (
      tester,
    ) async {
      repo.recipes
        ..clear()
        ..add(testRecipe(id: 'meat', name: 'Steak', kcal: 500, protein: 40));
      await pumpGap(tester, gap: 36, preference: DietaryPreference.vegan);

      final best = byKey('protein-gap-best');
      expect(
        find.descendant(of: best, matching: find.text('Tofu-Curry')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('protein-gap-panel'),
          matching: find.text('Steak'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: byKey('protein-gap-panel'),
          matching: find.text('Hähnchen-Reis-Pfanne'),
        ),
        findsNothing,
      );
    });

    testWidgets('profile could not be loaded → no concrete pick is made '
        '(diet cannot be verified)', (tester) async {
      await pumpGap(tester, profileFails: true);

      expect(byKey('protein-gap-none'), findsOneWidget);
      expect(find.textContaining('Ernährungsprofil'), findsOneWidget);
      expect(byKey('protein-gap-best'), findsNothing);
    });
  });

  group('Kein Kochen / Unterwegs stays truthful', () {
    testWidgets('never proposes a dish to cook; offers logging + planning', (
      tester,
    ) async {
      await pumpGap(tester, cookingBlocked: true);

      expect(byKey('protein-gap-no-cooking'), findsOneWidget);
      expect(byKey('protein-gap-best'), findsNothing);
      // Scoped to the panel: the ordinary "Meine Rezepte" cards below keep
      // their own plan buttons.
      final panel = byKey('protein-gap-panel');
      expect(
        find.descendant(
          of: panel,
          matching: find.text('Für Mahlzeit einplanen'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: panel,
          matching: find.text('Übernehmen & einplanen'),
        ),
        findsNothing,
      );
      expect(byKey('protein-gap-log-meal'), findsOneWidget);
      expect(byKey('protein-gap-plan-week'), findsOneWidget);
    });

    testWidgets('"Mahlzeit loggen" replaces the screen with nested Nutrition', (
      tester,
    ) async {
      await pumpGap(tester, cookingBlocked: true);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);

      await tester.tap(byKey('protein-gap-log-meal'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(byKey('protein-gap-panel'), findsNothing, reason: 'screen closed');
      expect(routeLog.openedNutrition, isTrue);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });
  });

  testWidgets('the ordinary Recipes screen has no protein panel', (
    tester,
  ) async {
    container = ProviderContainer(
      overrides: [
        recipesRepositoryProvider.overrideWithValue(repo),
        starterCatalogCacheProvider.overrideWithValue(InMemoryStarterCatalogCache()),
        activeWorkspaceIdProvider.overrideWithValue('ws-recipes-test'),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: RecipesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(byKey('protein-gap-panel'), findsNothing);
    expect(byKey('recipes-search-field'), findsOneWidget);
  });
}

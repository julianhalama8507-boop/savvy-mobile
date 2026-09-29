import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';

import 'support/fake_recipes.dart';

/// The Recipes screen: search over "Meine Rezepte", the clearly separate
/// "Rezept-Katalog", and the import entry point.
void main() {
  late FakeRecipesRepository repo;

  setUp(() {
    repo = FakeRecipesRepository(
      recipes: [
        testRecipe(
          id: 'r1',
          name: 'Protein-Pancakes',
          ingredients: const [('Skyr', 200, 'g'), ('Eier', 2, 'Stk')],
          kcal: 380,
          protein: 32,
        ),
        testRecipe(
          id: 'r2',
          name: 'Linsensuppe',
          ingredients: const [('Rote Linsen', 300, 'g'), ('Karotte', 2, 'Stk')],
          kcal: 350,
          protein: 20,
        ),
        testRecipe(
          id: 'r3',
          name: 'Bananen-Bowl',
          ingredients: const [('Haferflocken', 60, 'g'), ('Skyr', 250, 'g')],
        ),
      ],
      catalog: [
        testStarter(key: 'omnivor', name: 'Hähnchen-Reis-Pfanne'),
        testStarter(
          key: 'veggie',
          name: 'Gemüse-Curry',
          dietaryTag: 'vegetarian',
        ),
        testStarter(key: 'vegan1', name: 'Linsen-Dal', dietaryTag: 'vegan'),
      ],
    );
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recipesRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-recipes-test'),
        ],
        child: const MaterialApp(home: RecipesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(
      find.byKey(const ValueKey('recipes-search-field')),
      query,
    );
    await tester.pumpAndSettle();
  }

  Finder cardTitle(String name) => find.text(name);

  testWidgets('shows "Meine Rezepte" with a count, a search field, and the '
      'separate catalog + import entries', (tester) async {
    await pumpScreen(tester);

    expect(find.text('MEINE REZEPTE · 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-open-catalog')), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-open-import')), findsOneWidget);
    expect(find.text('Rezept-Katalog'), findsWidgets);
    expect(cardTitle('Protein-Pancakes'), findsOneWidget);
    expect(cardTitle('Linsensuppe'), findsOneWidget);
    expect(cardTitle('Bananen-Bowl'), findsOneWidget);
  });

  group('search', () {
    testWidgets('by recipe name', (tester) async {
      await pumpScreen(tester);

      await search(tester, 'linsensuppe');

      expect(cardTitle('Linsensuppe'), findsOneWidget);
      expect(cardTitle('Protein-Pancakes'), findsNothing);
      expect(cardTitle('Bananen-Bowl'), findsNothing);
      expect(find.text('MEINE REZEPTE · 1 von 3'), findsOneWidget);
    });

    testWidgets('by ingredient display name', (tester) async {
      await pumpScreen(tester);

      await search(tester, 'karotte');

      expect(cardTitle('Linsensuppe'), findsOneWidget);
      expect(cardTitle('Protein-Pancakes'), findsNothing);
    });

    testWidgets('an ingredient shared by several recipes finds all of them', (
      tester,
    ) async {
      await pumpScreen(tester);

      await search(tester, 'skyr');

      expect(cardTitle('Protein-Pancakes'), findsOneWidget);
      expect(cardTitle('Bananen-Bowl'), findsOneWidget);
      expect(cardTitle('Linsensuppe'), findsNothing);
      expect(find.text('MEINE REZEPTE · 2 von 3'), findsOneWidget);
    });

    testWidgets('an empty result is an explicit "nothing matched" state, '
        'not a spinner or a blank list', (tester) async {
      await pumpScreen(tester);

      await search(tester, 'schokolade');

      expect(
        find.byKey(const ValueKey('recipes-search-empty')),
        findsOneWidget,
      );
      expect(
        find.text('Keines deiner Rezepte passt zu „schokolade“.'),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(cardTitle('Protein-Pancakes'), findsNothing);
      // The way out is right there.
      expect(find.text('Suche zurücksetzen'), findsWidgets);
      expect(find.text('Im Rezept-Katalog suchen'), findsOneWidget);
    });

    testWidgets('resetting the search restores the full list', (tester) async {
      await pumpScreen(tester);
      await search(tester, 'schokolade');

      await tester.tap(find.widgetWithText(TextButton, 'Suche zurücksetzen'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('recipes-search-empty')), findsNothing);
      expect(find.text('MEINE REZEPTE · 3'), findsOneWidget);
      expect(cardTitle('Protein-Pancakes'), findsOneWidget);
    });

    testWidgets('the clear (x) button in the field resets the query', (
      tester,
    ) async {
      await pumpScreen(tester);
      await search(tester, 'skyr');

      await tester.tap(find.byTooltip('Suche zurücksetzen'));
      await tester.pumpAndSettle();

      expect(find.text('MEINE REZEPTE · 3'), findsOneWidget);
    });

    testWidgets('searching never touches the catalog or persists anything', (
      tester,
    ) async {
      await pumpScreen(tester);

      await search(tester, 'skyr');

      expect(repo.catalogRequests, isEmpty);
      expect(repo.createCalls, isEmpty);
      expect(repo.importedKeys, isEmpty);
    });
  });

  group('Rezept-Katalog still works', () {
    testWidgets('opens the catalog and lists starter recipes; browsing '
        'imports nothing', (tester) async {
      await pumpScreen(tester);

      await tester.tap(find.byKey(const ValueKey('recipes-open-catalog')));
      await tester.pumpAndSettle();

      expect(find.text('Hähnchen-Reis-Pfanne'), findsOneWidget);
      expect(find.text('Gemüse-Curry'), findsOneWidget);
      expect(find.text('Linsen-Dal'), findsOneWidget);
      expect(repo.importedKeys, isEmpty);
    });

    testWidgets('the dietary filter still narrows the catalog', (tester) async {
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('recipes-open-catalog')));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ChoiceChip, 'Vegan'));
      await tester.pumpAndSettle();

      expect(repo.catalogRequests.last, 'vegan');
      expect(find.text('Linsen-Dal'), findsOneWidget);
      expect(find.text('Hähnchen-Reis-Pfanne'), findsNothing);
      expect(find.text('Gemüse-Curry'), findsNothing);
    });

    testWidgets('"Übernehmen" imports exactly that entry into Meine Rezepte', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('recipes-open-catalog')));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Übernehmen').first);
      await tester.pumpAndSettle();

      expect(repo.importedKeys, ['omnivor']);
    });
  });

  group('import entry point', () {
    testWidgets('"Rezept importieren" opens the paste sheet', (tester) async {
      await pumpScreen(tester);

      await tester.tap(find.byKey(const ValueKey('recipes-open-import')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('recipe-import-text')), findsOneWidget);
      expect(repo.draftTexts, isEmpty, reason: 'opening must not call the AI');
    });
  });

  testWidgets('a workspace with no recipes explains how to get some and keeps '
      'the entries reachable', (tester) async {
    repo = FakeRecipesRepository();
    await pumpScreen(tester);

    expect(find.textContaining('Noch keine Rezepte'), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-open-catalog')), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-open-import')), findsOneWidget);
    expect(find.byKey(const ValueKey('recipes-search-empty')), findsNothing);
  });
}

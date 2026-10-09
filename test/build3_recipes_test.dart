import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/models/recipe_models.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';
import 'package:savvy/features/recipes/state/recipes_controller.dart';

import 'support/fake_recipes.dart';

/// Build 3 - a published POLAWARE recipe is simply THERE (no import), it is
/// read-only for everyone, and a user's edit becomes their own version that
/// lives on the server and can be reset.
void main() {
  late FakeRecipesRepository repo;

  setUp(() {
    repo = FakeRecipesRepository(
      recipes: [
        testRecipe(
          id: 'own',
          name: 'Omas Eintopf',
          ingredients: const [('Kartoffeln', 500, 'g')],
          kcal: 420,
          protein: 18,
        ),
        testRecipe(
          id: 'global',
          name: 'Hähnchen-Reis-Pfanne',
          ingredients: const [
            ('Reis', 150, 'g'),
            ('Pfeffer', 3, 'ml'),
            ('Olivenöl', 10, 'ml'),
          ],
          nameOnly: const {'Pfeffer'},
          kcal: 610,
          protein: 42,
          isGlobal: true,
        ),
      ],
    );
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        recipesRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-recipes-test'),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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

  Future<void> openMenu(WidgetTester tester, String id) async {
    await tester.ensureVisible(find.byKey(Key('recipe-menu-$id')));
    await tester.tap(find.byKey(Key('recipe-menu-$id')));
    await tester.pumpAndSettle();
  }

  group('contract', () {
    test(
      'global / variant flags are parsed; a legacy payload stays ordinary',
      () {
        final global = Recipe.fromJson({
          'id': 'g1',
          'workspace_id': 'ws-1',
          'name': 'Linsen-Dal',
          'servings': 2,
          'visibility_tag': 'household',
          'is_global': true,
          'catalog_key': 'r0003-linsen-dal',
          'is_user_variant': true,
          'variant_revision': 3,
          'ingredients': [
            {
              'id': 1,
              'product_key': 'pfeffer',
              'display_name': 'Pfeffer',
              'quantity': 3,
              'unit': 'ml',
              'ingredient_kind': 'spice',
              'show_quantity': false,
            },
          ],
        });
        expect(global.isGlobal, isTrue);
        expect(global.canDelete, isFalse);
        expect(global.catalogKey, 'r0003-linsen-dal');
        expect((global.isUserVariant, global.variantRevision), (true, 3));
        expect(global.ingredients.single.showQuantity, isFalse);
        expect(global.ingredients.single.quantity, 3, reason: 'truth is kept');

        final legacy = Recipe.fromJson({
          'id': 'w1',
          'workspace_id': 'ws-1',
          'name': 'Eigenes',
          'servings': 1,
          'ingredients': [
            {'id': 1, 'display_name': 'Pfeffer', 'quantity': 3, 'unit': 'ml'},
          ],
        });
        expect((legacy.isGlobal, legacy.isUserVariant), (false, false));
        expect(legacy.canDelete, isTrue);
        // No flag from the backend: the amount is shown, whatever the name is.
        expect(legacy.ingredients.single.showQuantity, isTrue);
      },
    );
  });

  group('controller', () {
    test('editing a global recipe shows the user\'s own version', () async {
      final c = container();
      final recipes = await c.read(recipesControllerProvider.future);
      final global = recipes.firstWhere((r) => r.id == 'global');

      final updated = await c
          .read(recipesControllerProvider.notifier)
          .updateRecipe(global, name: 'Meine Pfanne');

      expect(repo.updateCalls.single.recipeId, 'global');
      expect(updated.isUserVariant, isTrue);
      final shown = c
          .read(recipesControllerProvider)
          .requireValue
          .firstWhere((r) => r.id == 'global');
      expect((shown.name, shown.isUserVariant), ('Meine Pfanne', true));
      // Same identity: nothing was copied into the workspace.
      expect(c.read(recipesControllerProvider).requireValue, hasLength(2));
    });

    test('reset re-reads the original from the server', () async {
      final c = container();
      final recipes = await c.read(recipesControllerProvider.future);
      final notifier = c.read(recipesControllerProvider.notifier);
      final variant = await notifier.updateRecipe(
        recipes.firstWhere((r) => r.id == 'global'),
        name: 'Meine Pfanne',
      );

      await notifier.resetRecipeVariant(variant);

      expect(repo.resetIds, ['global']);
      final shown = c
          .read(recipesControllerProvider)
          .requireValue
          .firstWhere((r) => r.id == 'global');
      expect(
        (shown.name, shown.isUserVariant),
        ('Hähnchen-Reis-Pfanne', false),
      );
      expect(shown.isGlobal, isTrue);
    });
  });

  group('Recipes screen', () {
    testWidgets('a POLAWARE recipe is listed without any import step', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(find.text('Hähnchen-Reis-Pfanne'), findsOneWidget);
      expect(find.text('POLAWARE Rezept'), findsOneWidget);
      expect(repo.importedKeys, isEmpty);
      // The user's own recipe carries no origin label.
      expect(find.byKey(const Key('recipe-origin-own')), findsNothing);
    });

    testWidgets('a spice is a name; everything else keeps its amount', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(find.text('Pfeffer'), findsOneWidget);
      expect(find.textContaining('3 ml'), findsNothing);
      expect(find.text('Reis · 150 g'), findsOneWidget);
      expect(find.text('Olivenöl · 10 ml'), findsOneWidget);
    });

    testWidgets('a global recipe can be adapted, never deleted', (
      tester,
    ) async {
      await pumpScreen(tester);
      await openMenu(tester, 'global');
      expect(find.text('Für mich anpassen'), findsOneWidget);
      expect(find.text('Löschen'), findsNothing);
      expect(find.text('Original wiederherstellen'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await openMenu(tester, 'own');
      expect(find.text('Bearbeiten'), findsOneWidget);
      expect(find.text('Löschen'), findsOneWidget);
    });

    testWidgets('the user\'s version is labelled and can be reset', (
      tester,
    ) async {
      final original = repo.recipes.firstWhere((r) => r.id == 'global');
      repo.originals['global'] = original;
      repo.recipes[repo.recipes.indexOf(original)] = testRecipe(
        id: 'global',
        name: 'Meine Pfanne',
        ingredients: const [('Reis', 200, 'g')],
        kcal: 640,
        protein: 44,
        isGlobal: true,
        isUserVariant: true,
      );
      await pumpScreen(tester);

      expect(find.text('Deine Version'), findsOneWidget);
      expect(find.text('POLAWARE Rezept'), findsNothing);

      await openMenu(tester, 'global');
      expect(find.text('Löschen'), findsNothing);
      await tester.tap(find.text('Original wiederherstellen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recipe-reset-confirm')));
      await tester.pumpAndSettle();

      expect(repo.resetIds, ['global']);
      expect(find.text('Hähnchen-Reis-Pfanne'), findsOneWidget);
      expect(find.text('POLAWARE Rezept'), findsOneWidget);
      expect(find.text('Deine Version'), findsNothing);
      expect(repo.deletedIds, isEmpty);
    });
  });
}

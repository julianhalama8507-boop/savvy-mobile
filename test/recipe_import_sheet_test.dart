import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/models/recipe_draft_models.dart';
import 'package:savvy/features/recipes/widgets/recipe_import_sheet.dart';

import 'support/fake_recipes.dart';

/// "Rezept importieren": pasted text → AI draft → editable review →
/// explicit save through the canonical `createRecipe`. The AI result is only
/// ever a draft; unknown facts stay unknown until the user resolves them.
void main() {
  late FakeRecipesRepository repo;
  late int manualOpened;

  const pasted =
      'Protein-Pancakes\nFür 2 Personen\n200 g Skyr\n2 Eier\n'
      'Etwas Zimt';

  /// The text stated servings and Skyr fully, but NOT Eier's unit and NOT
  /// Zimt's quantity or unit.
  const draft = RecipeDraftResult(
    name: 'Protein-Pancakes',
    servings: 2,
    ingredients: [
      RecipeDraftIngredient(displayName: 'Skyr', quantity: 200, unit: 'g'),
      RecipeDraftIngredient(displayName: 'Eier', quantity: 2, unit: null),
      RecipeDraftIngredient(displayName: 'Zimt'),
    ],
    status: 'ok',
    provider: 'openai',
    degraded: false,
    requestId: 'req-1',
  );

  setUp(() {
    repo = FakeRecipesRepository();
    manualOpened = 0;
  });

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recipesRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-recipes-test'),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => ElevatedButton(
                    onPressed:
                        () => showRecipeImportSheet(
                          context,
                          onManual: () => manualOpened++,
                        ),
                    child: const Text('open'),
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

  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> paste(WidgetTester tester, [String text = pasted]) async {
    await tester.enterText(byKey('recipe-import-text'), text);
    await tester.pump();
  }

  Future<void> extract(WidgetTester tester) =>
      tapVisible(tester, byKey('recipe-import-extract'));

  Future<void> reachReview(
    WidgetTester tester, [
    RecipeDraftResult result = draft,
  ]) async {
    repo.nextDraft = result;
    await openSheet(tester);
    await paste(tester);
    await extract(tester);
  }

  group('paste → extract', () {
    testWidgets('sends the pasted text to the recipe-draft endpoint and '
        'shows an editable draft labelled as AI output', (tester) async {
      repo.nextDraft = draft;
      await openSheet(tester);
      await paste(tester);

      await extract(tester);

      expect(repo.draftTexts, [pasted]);
      expect(byKey('recipe-import-draft-label'), findsOneWidget);
      expect(find.text('KI-ENTWURF – BITTE PRÜFEN'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Protein-Pancakes'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, 'Skyr'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Zimt'), findsOneWidget);
    });

    testWidgets('extraction alone persists nothing', (tester) async {
      await reachReview(tester);

      expect(repo.createCalls, isEmpty);
      expect(repo.recipes, isEmpty);
    });

    testWidgets('shows a loading state and blocks a second request while '
        'the first is in flight', (tester) async {
      repo
        ..nextDraft = draft
        ..draftGate = Completer<void>();
      await openSheet(tester);
      await paste(tester);

      await tester.tap(byKey('recipe-import-extract'));
      await tester.pump();

      expect(find.text('Analysiere Rezept …'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Analysiere Rezept …'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull, reason: 'single-flight');

      repo.draftGate!.complete();
      await tester.pumpAndSettle();

      expect(repo.draftTexts.length, 1);
      expect(byKey('recipe-import-draft-label'), findsOneWidget);
    });

    testWidgets('an empty paste asks for the recipe text and never calls the '
        'AI', (tester) async {
      await openSheet(tester);

      await extract(tester);

      expect(find.text('Füge den Rezepttext ein.'), findsOneWidget);
      expect(repo.draftTexts, isEmpty);
    });

    testWidgets('a bare URL asks for the recipe text and never calls the AI '
        '(no server-side fetching)', (tester) async {
      await openSheet(tester);
      await paste(tester, 'https://www.chefkoch.de/rezepte/123/pancakes.html');

      await extract(tester);

      expect(find.text('Füge den Rezepttext ein.'), findsOneWidget);
      expect(repo.draftTexts, isEmpty);
    });

    testWidgets('recipe text that merely contains a link is sent', (
      tester,
    ) async {
      repo.nextDraft = draft;
      await openSheet(tester);
      await paste(tester, '$pasted\nQuelle: https://example.com/x');

      await extract(tester);

      expect(repo.draftTexts.length, 1);
    });

    testWidgets('a genuine "no recipe found" result is a calm message, not '
        'a fabricated draft', (tester) async {
      repo.nextDraft = const RecipeDraftResult(
        status: 'ok',
        provider: 'openai',
        degraded: false,
        requestId: 'req-2',
      );
      await openSheet(tester);
      await paste(tester, 'Heute war ein schöner Tag.');

      await extract(tester);

      expect(find.textContaining('Kein Rezept erkannt'), findsOneWidget);
      expect(byKey('recipe-import-draft-label'), findsNothing);
    });
  });

  group('failure keeps the text and offers the manual path', () {
    testWidgets('provider not configured', (tester) async {
      repo.nextDraft = const RecipeDraftResult(
        status: 'unavailable',
        provider: 'unavailable',
        degraded: true,
        errorCode: 'ai_disabled',
        requestId: 'req-3',
      );
      await openSheet(tester);
      await paste(tester);

      await extract(tester);

      expect(find.textContaining('nicht konfiguriert'), findsOneWidget);
      expect(
        find.text(pasted),
        findsOneWidget,
        reason: 'the pasted text must stay visible',
      );
      expect(byKey('recipe-import-manual'), findsOneWidget);
      expect(byKey('recipe-import-draft-label'), findsNothing);
      expect(repo.createCalls, isEmpty);
    });

    testWidgets('provider timeout', (tester) async {
      repo.nextDraft = const RecipeDraftResult(
        status: 'unavailable',
        provider: 'unavailable',
        degraded: true,
        errorCode: 'ai_timeout',
        requestId: 'req-4',
      );
      await openSheet(tester);
      await paste(tester);

      await extract(tester);

      expect(find.textContaining('nicht rechtzeitig'), findsOneWidget);
      expect(find.text(pasted), findsOneWidget);
    });

    testWidgets('an API error (e.g. rate limited) shows its safe message '
        'and keeps the text', (tester) async {
      repo.failDraftWith = const ApiException(
        message:
            'Zu viele Anfragen - bitte in einer Minute erneut '
            'versuchen.',
        statusCode: 429,
      );
      await openSheet(tester);
      await paste(tester);

      await extract(tester);

      expect(find.textContaining('Zu viele Anfragen'), findsOneWidget);
      expect(find.text(pasted), findsOneWidget);
    });

    testWidgets('a non-API failure is a calm generic message', (tester) async {
      repo.failDraftWith = StateError('boom');
      await openSheet(tester);
      await paste(tester);

      await extract(tester);

      expect(find.textContaining('nicht durchgeführt'), findsOneWidget);
      expect(find.text(pasted), findsOneWidget);
    });

    testWidgets('"Lieber manuell anlegen" closes the sheet and hands over to '
        'the normal editor without persisting anything', (tester) async {
      await openSheet(tester);
      await paste(tester);

      await tapVisible(tester, byKey('recipe-import-manual'));

      expect(manualOpened, 1);
      expect(byKey('recipe-import-text'), findsNothing);
      expect(repo.createCalls, isEmpty);
    });
  });

  group('editable review', () {
    testWidgets('unknown facts are shown empty, never defaulted', (
      tester,
    ) async {
      await reachReview(tester);

      final eierUnit = tester.widget<TextField>(field('Einheit').at(1));
      final zimtQty = tester.widget<TextField>(field('Menge').at(2));
      final zimtUnit = tester.widget<TextField>(field('Einheit').at(2));
      expect(eierUnit.controller!.text, '');
      expect(zimtQty.controller!.text, '');
      expect(zimtUnit.controller!.text, '');
      // Stated facts are carried over exactly.
      expect(
        tester.widget<TextField>(field('Menge').at(0)).controller!.text,
        '200',
      );
      expect(
        tester.widget<TextField>(field('Einheit').at(0)).controller!.text,
        'g',
      );
    });

    testWidgets('missing servings stay empty (no default)', (tester) async {
      await reachReview(
        tester,
        const RecipeDraftResult(
          name: 'X',
          ingredients: [
            RecipeDraftIngredient(
              displayName: 'Skyr',
              quantity: 100,
              unit: 'g',
            ),
          ],
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'r',
        ),
      );

      expect(tester.widget<TextField>(field('Portionen')).controller!.text, '');
    });

    testWidgets('name, servings and every ingredient field are editable, '
        'rows can be removed and added', (tester) async {
      await reachReview(tester);

      await tester.enterText(field('Name'), 'Skyr-Pancakes');
      await tester.enterText(field('Portionen'), '3');
      await tester.enterText(field('Zutat').first, 'Magerquark');
      await tester.enterText(field('Menge').first, '250');
      await tester.enterText(field('Einheit').first, 'g');
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Skyr-Pancakes'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Magerquark'), findsOneWidget);

      await tapVisible(tester, find.byTooltip('Zutat entfernen').last);
      expect(find.widgetWithText(TextField, 'Zimt'), findsNothing);
      expect(field('Zutat'), findsNWidgets(2));

      await tapVisible(tester, byKey('recipe-import-add-row'));
      expect(field('Zutat'), findsNWidgets(3));
    });

    testWidgets('AI-supplied nutrition is prefilled and labelled as taken '
        'from the text; absent nutrition stays empty', (tester) async {
      await reachReview(
        tester,
        const RecipeDraftResult(
          name: 'Skyr-Bowl',
          servings: 1,
          ingredients: [
            RecipeDraftIngredient(
              displayName: 'Skyr',
              quantity: 250,
              unit: 'g',
            ),
          ],
          kcal: 320,
          proteinG: 32,
          carbsG: 28,
          fatG: 6,
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'r',
        ),
      );

      expect(tester.widget<TextField>(field('kcal')).controller!.text, '320');
      expect(find.textContaining('Aus dem Text übernommen'), findsOneWidget);
    });

    testWidgets('no nutrition in the text → empty fields with an honest '
        'note', (tester) async {
      await reachReview(tester);

      expect(tester.widget<TextField>(field('kcal')).controller!.text, '');
      expect(find.textContaining('Im Text nicht angegeben'), findsOneWidget);
    });

    testWidgets('"Zurück zum Text" returns to the paste step with the text '
        'intact', (tester) async {
      await reachReview(tester);

      await tapVisible(tester, byKey('recipe-import-back'));

      expect(byKey('recipe-import-text'), findsOneWidget);
      expect(find.text(pasted), findsOneWidget);
      expect(repo.createCalls, isEmpty);
    });
  });

  group('saving goes through the canonical Recipe create path', () {
    testWidgets('missing servings block the save', (tester) async {
      await reachReview(
        tester,
        const RecipeDraftResult(
          name: 'Bowl',
          ingredients: [
            RecipeDraftIngredient(
              displayName: 'Skyr',
              quantity: 100,
              unit: 'g',
            ),
          ],
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'r',
        ),
      );

      await tapVisible(tester, byKey('recipe-import-save'));

      expect(find.textContaining('Anzahl Portionen'), findsOneWidget);
      expect(repo.createCalls, isEmpty);
    });

    testWidgets('an ingredient with a missing quantity/unit blocks the save '
        'and names the ingredient — no default is injected', (tester) async {
      await reachReview(tester);

      await tapVisible(tester, byKey('recipe-import-save'));

      expect(
        find.textContaining('"Eier"'),
        findsOneWidget,
        reason: 'the first unresolved ingredient is named',
      );
      expect(find.text('Fehlt'), findsWidgets);
      expect(repo.createCalls, isEmpty);
    });

    testWidgets('resolving every unknown lets the save through with exactly '
        'the reviewed values', (tester) async {
      await reachReview(tester);

      await tester.enterText(field('Einheit').at(1), 'Stk');
      await tester.enterText(field('Menge').at(2), '1');
      await tester.enterText(field('Einheit').at(2), 'TL');
      await tester.pump();
      await tapVisible(tester, byKey('recipe-import-save'));

      expect(repo.createCalls.length, 1);
      final call = repo.createCalls.single;
      expect(call['workspaceId'], 'ws-recipes-test');
      expect(call['name'], 'Protein-Pancakes');
      expect(call['servings'], 2);
      expect(call['ingredients'], [
        {'display_name': 'Skyr', 'quantity': 200.0, 'unit': 'g'},
        {'display_name': 'Eier', 'quantity': 2.0, 'unit': 'Stk'},
        {'display_name': 'Zimt', 'quantity': 1.0, 'unit': 'TL'},
      ]);
      expect(
        call['nutrition'],
        isNull,
        reason: 'no nutrition was stated, so none is invented',
      );
      // A normal Recipe now exists and the sheet is gone.
      expect(repo.recipes.single.name, 'Protein-Pancakes');
      expect(byKey('recipe-import-draft-label'), findsNothing);
      expect(find.textContaining('gespeichert'), findsOneWidget);
    });

    testWidgets('removing the unresolved ingredient also unblocks the save', (
      tester,
    ) async {
      await reachReview(tester);

      // Drop Eier (row 1) and Zimt (row 2) — only fully-known Skyr remains.
      await tapVisible(tester, find.byTooltip('Zutat entfernen').at(2));
      await tapVisible(tester, find.byTooltip('Zutat entfernen').at(1));
      await tapVisible(tester, byKey('recipe-import-save'));

      expect(repo.createCalls.length, 1);
      expect(repo.createCalls.single['ingredients'], [
        {'display_name': 'Skyr', 'quantity': 200.0, 'unit': 'g'},
      ]);
    });

    testWidgets('a reviewed nutrition snapshot is saved together, per '
        'serving', (tester) async {
      await reachReview(
        tester,
        const RecipeDraftResult(
          name: 'Skyr-Bowl',
          servings: 1,
          ingredients: [
            RecipeDraftIngredient(
              displayName: 'Skyr',
              quantity: 250,
              unit: 'g',
            ),
          ],
          kcal: 320,
          proteinG: 32,
          carbsG: 28,
          fatG: 6,
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'r',
        ),
      );

      await tester.enterText(field('kcal'), '330');
      await tester.pump();
      await tapVisible(tester, byKey('recipe-import-save'));

      expect(repo.createCalls.single['nutrition'], {
        'default_kcal': 330.0,
        'default_protein_g': 32.0,
        'default_carbs_g': 28.0,
        'default_fat_g': 6.0,
      });
    });

    testWidgets('a partly filled nutrition snapshot is rejected, not '
        'completed with zeros', (tester) async {
      await reachReview(
        tester,
        const RecipeDraftResult(
          name: 'Bowl',
          servings: 1,
          ingredients: [
            RecipeDraftIngredient(
              displayName: 'Skyr',
              quantity: 250,
              unit: 'g',
            ),
          ],
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'r',
        ),
      );

      await tester.enterText(field('kcal'), '300');
      await tester.pump();
      await tapVisible(tester, byKey('recipe-import-save'));

      expect(find.textContaining('alle vier Nährwertfelder'), findsOneWidget);
      expect(repo.createCalls, isEmpty);
    });

    testWidgets('a save failure keeps the reviewed draft and shows the '
        'error', (tester) async {
      repo.failCreateWith = const ApiException(
        message: 'Rezept existiert schon.',
        statusCode: 409,
      );
      await reachReview(tester);
      await tester.enterText(field('Einheit').at(1), 'Stk');
      await tester.enterText(field('Menge').at(2), '1');
      await tester.enterText(field('Einheit').at(2), 'TL');
      await tester.pump();

      await tapVisible(tester, byKey('recipe-import-save'));

      expect(find.text('Rezept existiert schon.'), findsOneWidget);
      expect(
        byKey('recipe-import-draft-label'),
        findsOneWidget,
        reason: 'the user must not lose their reviewed draft',
      );
    });
  });

  group('cancel does not persist', () {
    testWidgets('"Verwerfen" closes the reviewed draft without saving', (
      tester,
    ) async {
      await reachReview(tester);

      await tapVisible(tester, byKey('recipe-import-discard'));

      expect(byKey('recipe-import-draft-label'), findsNothing);
      expect(repo.createCalls, isEmpty);
      expect(repo.recipes, isEmpty);
    });

    testWidgets('dismissing the sheet (tap outside) does not persist either', (
      tester,
    ) async {
      await reachReview(tester);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(repo.createCalls, isEmpty);
      expect(repo.recipes, isEmpty);
    });
  });
}

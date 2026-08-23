import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/widgets/next_best_action_card.dart';

/// SPEC-016A — `NextBestActionCard`: renders the Top-1 candidate, routes to
/// the right world on tap, and never offers a reroll affordance (the
/// deterministic Next Best Action has no candidate pool to reroll from).

NextBestAction _action({
  NextBestActionType type = NextBestActionType.expiry,
  String title = 'Magerquark heute verbrauchen',
  String reason = 'Läuft morgen ab.',
  NextBestActionDestination destination = NextBestActionDestination.kitchen,
}) =>
    NextBestAction(
      type: type,
      title: title,
      reason: reason,
      reasonFacts: const NextBestActionReasonFacts(count: 1),
      action: NextBestActionActionPayload(
        destination: destination,
        itemIds: const [1],
      ),
    );

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required NextBestAction? action,
  String dayState = 'IN_PROGRESS',
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: NextBestActionCard(action: action, dayState: dayState),
        ),
      ),
    ),
  );
  return container;
}

void main() {
  group('NextBestActionCard — rendering', () {
    testWidgets('renders the candidate title and reason', (tester) async {
      await _pump(tester, action: _action());
      expect(find.text('Magerquark heute verbrauchen'), findsOneWidget);
      expect(find.text('Läuft morgen ab.'), findsOneWidget);
    });

    testWidgets('never renders a reroll affordance', (tester) async {
      await _pump(tester, action: _action());
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
      expect(find.textContaining('Überspringen'), findsNothing);
    });

    testWidgets('null action + IN_PROGRESS renders the calm empty state, '
        'not the day-complete state', (tester) async {
      await _pump(tester, action: null, dayState: 'IN_PROGRESS');
      expect(find.text('Alles Wichtige ist im Blick.'), findsOneWidget);
      expect(find.text('Tag abgeschlossen! 🎉'), findsNothing);
    });

    testWidgets('null action + DAY_COMPLETE renders the day-complete state',
        (tester) async {
      await _pump(tester, action: null, dayState: 'DAY_COMPLETE');
      expect(find.text('Tag abgeschlossen! 🎉'), findsOneWidget);
      expect(find.text('Alles Wichtige ist im Blick.'), findsNothing);
    });
  });

  group('NextBestActionCard — typed navigation', () {
    testWidgets('expiry routes to the Kitchen tab', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.expiry,
          destination: NextBestActionDestination.kitchen,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.kitchen);
    });

    testWidgets('shopping_shortfall routes to the Shopping tab',
        (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.shoppingShortfall,
          title: 'Milch für heute einkaufen',
          reason: 'Fehlt für dein geplantes Abendessen.',
          destination: NextBestActionDestination.shopping,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.shopping);
    });

    testWidgets('nutrition_gap routes to the Nutrition tab', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.nutritionGap,
          title: '58 g Protein offen',
          reason: 'Dein heutiges Proteinziel ist noch deutlich offen.',
          destination: NextBestActionDestination.nutrition,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.nutrition);
    });

    testWidgets('the "Öffnen" button triggers the same navigation as the tap',
        (tester) async {
      final container = await _pump(
        tester,
        action: _action(destination: NextBestActionDestination.kitchen),
      );
      await tester.tap(find.text('Öffnen'));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.kitchen);
    });

    testWidgets('recipe_suggestion opens RecipesScreen via Navigator.push '
        '(no bottom-nav tab to switch to)', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          title: 'Koche heute Omelett',
          reason: 'Alles dafür ist da und Eier laufen heute ab.',
          destination: NextBestActionDestination.recipes,
        ),
      );
      final tabBefore = container.read(selectedTabProvider);

      await tester.tap(find.byType(NextBestActionCard));
      await tester.pumpAndSettle();

      expect(find.byType(RecipesScreen), findsOneWidget);
      // Never a tab switch for this destination — there is no
      // `SavvyTab.recipes`; the screen is pushed instead.
      expect(container.read(selectedTabProvider), tabBefore);
    });

    testWidgets('planned_meal routes to the Today tab', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          reason: 'Alles dafür ist bereits da.',
          destination: NextBestActionDestination.today,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.today);
    });
  });

  group('NextBestActionCard — planned_meal rendering', () {
    testWidgets('renders the planned_meal title and reason', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          reason: 'Alles dafür ist da und Magerquark läuft heute ab.',
          destination: NextBestActionDestination.today,
        ),
      );
      expect(find.text('Koche heute Bolognese'), findsOneWidget);
      expect(
        find.text('Alles dafür ist da und Magerquark läuft heute ab.'),
        findsOneWidget,
      );
    });

    testWidgets('planned_meal never renders a reroll affordance either',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
        ),
      );
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
    });
  });

  group('NextBestActionCard — recipe_suggestion rendering', () {
    testWidgets('renders the recipe_suggestion title and reason', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          title: 'Koche heute Omelett',
          reason: 'Alles dafür ist da und Eier laufen heute ab.',
          destination: NextBestActionDestination.recipes,
        ),
      );
      expect(find.text('Koche heute Omelett'), findsOneWidget);
      expect(
        find.text('Alles dafür ist da und Eier laufen heute ab.'),
        findsOneWidget,
      );
    });

    testWidgets('recipe_suggestion never renders a reroll affordance either',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          destination: NextBestActionDestination.recipes,
        ),
      );
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
    });
  });
}

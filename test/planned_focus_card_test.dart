import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/widgets/planned_focus_card.dart';

TodayPlannedFocus _focus({
  String slot = 'dinner',
  String? recipeId = 'r1',
  bool overdue = false,
  int? total = 5,
  int? available = 4,
  List<String> missing = const [],
  bool? makeable = true,
  int others = 0,
}) => TodayPlannedFocus(
  mealId: 'm1',
  recipeId: recipeId,
  name: 'Protein-Pasta',
  slot: slot,
  servings: 2,
  overdue: overdue,
  ingredientsTotal: total,
  ingredientsAvailable: available,
  missingIngredientNames: missing,
  makeable: makeable,
  otherPendingCount: others,
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  TodayPlannedFocus f,
) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: PlannedFocusCard(focus: f))),
    ),
  );
  return container;
}

void main() {
  testWidgets('dinner with all ingredients leads with Jetzt kochen', (
    tester,
  ) async {
    await _pump(tester, _focus(available: 5));
    expect(find.text('HEUTE ABEND · ABENDESSEN'), findsOneWidget);
    expect(find.text('Protein-Pasta'), findsOneWidget);
    expect(find.text('2 Portionen · 5/5 Zutaten vorhanden'), findsOneWidget);
    expect(find.text('Jetzt kochen'), findsOneWidget);
    expect(find.text('Schon gekocht? Abhaken'), findsOneWidget);
  });

  testWidgets('missing ingredients switch CTA to shopping and route there', (
    tester,
  ) async {
    final c = await _pump(
      tester,
      _focus(missing: ['Tomaten'], makeable: false, others: 1),
    );
    expect(find.text('Fehlt: Tomaten'), findsOneWidget);
    expect(find.text('Jetzt kochen'), findsNothing);
    expect(find.text('+1 weitere Mahlzeit heute'), findsOneWidget);
    await tester.tap(find.text('Fehlende Zutaten ansehen'));
    expect(c.read(selectedTabProvider), SavvyTab.shopping);
  });

  testWidgets('meal without recipe shows no fabricated ingredient facts', (
    tester,
  ) async {
    await _pump(
      tester,
      _focus(recipeId: null, total: null, available: null, makeable: null),
    );
    expect(find.textContaining('Zutaten vorhanden'), findsNothing);
    expect(find.text('Als gekocht abhaken'), findsOneWidget);
  });

  testWidgets('overdue slot is labelled as still open', (tester) async {
    await _pump(tester, _focus(slot: 'breakfast', overdue: true));
    expect(find.text('NOCH OFFEN · FRÜHSTÜCK'), findsOneWidget);
  });

  test('planned_focus parses, null stays null', () {
    final f = TodayPlannedFocus.fromJson({
      'meal_id': 'm',
      'name': 'X',
      'slot': 'lunch',
      'servings': 1,
      'other_pending_count': 2,
    });
    expect(f.ingredientsTotal, isNull);
    expect(f.makeable, isNull);
    expect(f.otherPendingCount, 2);
  });
}

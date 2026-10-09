import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/meals/data/meals_repository.dart';
import 'package:savvy/features/meals/models/meal_plan_models.dart';
import 'package:savvy/features/meals/widgets/weekly_planner_sheet.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/widgets/weekly_planner_entry_card.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';
import 'weekly_plan_controller_test.dart' show FakeMealsRepository;

/// POL-57 P0E — widget-level tests for the Weekly Planner sheet and its
/// Today entry point: the mode/dietary question, honest result rendering
/// (created meals, conflicts, never a fabricated "all planned"), and error
/// surfacing.
void main() {
  Widget buildTestApp(FakeMealsRepository repo) {
    return ProviderScope(
      overrides: [
        mealsRepositoryProvider.overrideWithValue(repo),
        shoppingRepositoryProvider.overrideWithValue(FakeShoppingRepository()),
        todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
        activeWorkspaceIdProvider.overrideWithValue('ws-sheet-test'),
        activeUserIdProvider.overrideWithValue(1),
        householdSnapshotProvider.overrideWithValue(
          Household.soloFallback('ws-sheet-test', 1),
        ),
        availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showWeeklyPlannerSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows the mode question with both options and a dietary '
      'selector', (tester) async {
    await tester.pumpWidget(buildTestApp(FakeMealsRepository()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Wie möchtest du die nächsten Tage essen?'), findsOneWidget);
    expect(find.text('Frisch kochen'), findsOneWidget);
    expect(find.text('Meal Prep'), findsOneWidget);
    expect(find.text('Vegetarisch'), findsOneWidget);
    expect(find.text('Vegan'), findsOneWidget);
    expect(find.text('Plan erstellen'), findsOneWidget);
  });

  testWidgets('generating a plan shows the real created meals and sends '
      'the selected mode/dietary', (tester) async {
    final repo = FakeMealsRepository()
      ..nextResult = WeeklyPlanResult(
        created: [
          MealPlanItem(
            id: 'm1', date: DateTime(2026, 9, 29), slot: 'dinner',
            name: 'Linsensuppe', recipeId: 'r1', servings: 1,
            status: 'pending', plannedKcal: 350,
          ),
        ],
        conflicts: const [],
        recipeIdsUsed: const ['r1'],
      );
    await tester.pumpWidget(buildTestApp(repo));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Meal Prep'));
    await tester.tap(find.text('Vegan'));
    await tester.tap(find.text('Plan erstellen'));
    await tester.pumpAndSettle();

    expect(repo.generateCalls.single['mode'], 'meal_prep');
    expect(repo.generateCalls.single['dietary'], 'vegan');
    expect(find.text('1 Mahlzeiten geplant.'), findsOneWidget);
    expect(find.text('Linsensuppe'), findsOneWidget);
    expect(find.text('Fertig'), findsOneWidget);
  });

  testWidgets('conflicts are shown honestly, never hidden or claimed as '
      'planned', (tester) async {
    final repo = FakeMealsRepository()
      ..nextResult = WeeklyPlanResult(
        created: [
          MealPlanItem(
            id: 'm1', date: DateTime(2026, 9, 30), slot: 'dinner',
            name: 'Reispfanne', recipeId: 'r2', servings: 1,
            status: 'pending', plannedKcal: 400,
          ),
        ],
        conflicts: [WeeklyPlanConflict(date: DateTime(2026, 9, 29), slot: 'dinner')],
        recipeIdsUsed: const ['r2'],
      );
    await tester.pumpWidget(buildTestApp(repo));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan erstellen'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('1 Termine waren schon belegt'),
      findsOneWidget,
    );
  });

  testWidgets('a backend failure renders its safe message, not a crash',
      (tester) async {
    final repo = FakeMealsRepository()..failWith = Exception('boom');
    await tester.pumpWidget(buildTestApp(repo));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan erstellen'));
    await tester.pumpAndSettle();

    expect(find.text('Plan konnte nicht erstellt werden.'), findsOneWidget);
    // Still on the question step, not stuck in a broken result view.
    expect(find.text('Plan erstellen'), findsOneWidget);
  });

  testWidgets('WeeklyPlannerEntryCard opens the sheet', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mealsRepositoryProvider.overrideWithValue(FakeMealsRepository()),
          shoppingRepositoryProvider.overrideWithValue(FakeShoppingRepository()),
          todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
          activeWorkspaceIdProvider.overrideWithValue('ws-sheet-test'),
          activeUserIdProvider.overrideWithValue(1),
          householdSnapshotProvider.overrideWithValue(
            Household.soloFallback('ws-sheet-test', 1),
          ),
          availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
        ],
        child: const MaterialApp(
          home: Scaffold(body: WeeklyPlannerEntryCard()),
        ),
      ),
    );

    expect(find.text('Wochenplan'), findsOneWidget);
    await tester.tap(find.byType(WeeklyPlannerEntryCard));
    await tester.pumpAndSettle();

    expect(find.text('Wie möchtest du die nächsten Tage essen?'), findsOneWidget);
  });
}

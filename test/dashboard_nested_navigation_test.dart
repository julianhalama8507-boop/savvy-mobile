import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/today/today_screen.dart';
import 'package:savvy/features/today/widgets/live_dashboard_tiles.dart';
import 'package:savvy/features/today/widgets/macro_donut_card.dart';

import 'support/nested_overrides.dart';
import 'support/northstar_fixtures.dart';
import 'support/northstar_meal_fixtures.dart';
import 'support/route_log.dart';

const _macros = MacroSummary(
  total: 500,
  goal: 2000,
  remaining: 1500,
  pct: 0.25,
  over: false,
  carbs: 50,
  protein: 30,
  fat: 20,
  carbsGoal: 200,
  proteinGoal: 150,
  fatGoal: 67,
);

Map<String, dynamic> _todayJson() => {
  'workspace_id': 'ws-1',
  'date': '2026-10-03',
  'day_state': 'IN_PROGRESS',
  'recommendation': {
    'plan_id': null,
    'slot': null,
    'recipe': null,
    'reason': null,
  },
  'next_best_action': null,
  'tiles': <dynamic>[],
  'macros': {
    'total': 500.0,
    'goal': 2000,
    'remaining': 1500.0,
    'pct': 0.25,
    'over': false,
    'carbs': 50.0,
    'protein': 30.0,
    'fat': 20.0,
    'carbs_goal': 200,
    'protein_goal': 150,
    'fat_goal': 67,
  },
  'plan': <dynamic>[],
  'planned_focus': {
    'meal_id': 'm1',
    'recipe_id': 'r1',
    'name': 'Protein-Pasta',
    'slot': 'dinner',
    'servings': 2,
    'overdue': false,
    'ingredients_total': 5,
    'ingredients_available': 5,
    'missing_ingredient_names': <dynamic>[],
    'makeable': true,
    'other_pending_count': 0,
  },
};

class _FakeToday extends TodayController {
  @override
  Future<TodayResponse> build() async => TodayResponse.fromJson(_todayJson());
}

void main() {
  testWidgets('macro card shows the explicit Ernährung entry only when wired', (
    tester,
  ) async {
    var opened = 0;
    Widget card({VoidCallback? onOpen}) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MacroDonutCard(
            macros: _macros,
            plan: const [],
            recipeNameFor: (_) => null,
            onOpenNutrition: onOpen,
          ),
        ),
      ),
    );

    await tester.pumpWidget(card());
    expect(find.byKey(const Key('open-nutrition-button')), findsNothing);

    await tester.pumpWidget(card(onOpen: () => opened++));
    await tester.tap(find.byKey(const Key('open-nutrition-button')));
    expect(opened, 1);
  });

  Future<void> pumpCard(
    WidgetTester tester, {
    required Size size,
    required double textScale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MacroDonutCard(
                macros: _macros,
                plan: const [],
                recipeNameFor: (_) => null,
                onOpenNutrition: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('macro card reflows at 320x568 with 2x text: no overflow, '
      'nothing hidden, Nutrition reachable', (tester) async {
    await pumpCard(tester, size: const Size(320, 568), textScale: 2);
    expect(tester.takeException(), isNull);

    for (final label in ['Protein', 'Carbs', 'Fett', '30/150g', '500']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    final button = find.byKey(const Key('open-nutrition-button'));
    expect(button, findsOneWidget);
    final rect = tester.getRect(button);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(320));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(568));
    // Stacked fallback: the macro labels sit below the donut value.
    expect(
      tester.getTopLeft(find.text('Protein')).dy,
      greaterThan(tester.getTopLeft(find.text('500')).dy),
    );
  });

  testWidgets('macro card keeps the side-by-side layout on a normal phone', (
    tester,
  ) async {
    await pumpCard(tester, size: const Size(390, 844), textScale: 1);
    expect(tester.takeException(), isNull);
    // Donut left, macro bars right: the label is right of the donut value.
    expect(
      tester.getTopLeft(find.text('Protein')).dx,
      greaterThan(tester.getTopRight(find.text('500')).dx),
    );
    expect(find.byKey(const Key('open-nutrition-button')), findsOneWidget);
  });

  testWidgets('the expiry tile opens the nested Kitchen, not a root tab', (
    tester,
  ) async {
    final log = RouteLog();
    final container = ProviderContainer(
      overrides: [
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        ...nestedScreenOverrides(),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorObservers: [log],
          home: const Scaffold(
            body: SizedBox(
              height: dashboardTileHeight,
              child: LiveExpiryTile(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(LiveExpiryTile));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(log.openedKitchen, isTrue);
    expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });

  // The REAL Dashboard composition (TodayScreen with the Phase-6 entrance
  // wrappers, accent planned-meal card, context pills, tiles and the Macro
  // card) — the isolated MacroDonutCard test alone cannot catch an overflow in
  // a sibling or a wrapper.
  Future<void> pumpDashboard(
    WidgetTester tester, {
    required Size size,
    required double textScale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          ...nestedScreenOverrides(nutrition: false),
          northstarShoppingRepositoryProvider.overrideWithValue(
            FakeNorthstarRepository(),
          ),
          todayControllerProvider.overrideWith(_FakeToday.new),
          northstarMealRepositoryProvider.overrideWithValue(FakeMealRepository()),
          mealSurfaceClockProvider.overrideWithValue(() => DateTime(2026, 10, 6, 18)),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: const Scaffold(body: TodayScreen()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    'real Dashboard at 320x568 with 2x text: no overflow anywhere, macro '
    'values visible, Nutrition reachable',
    (tester) async {
      await pumpDashboard(tester, size: const Size(320, 568), textScale: 2);
      expect(tester.takeException(), isNull);
      // Both context pills stay present (their labels wrap, never vanish).
      for (final pill in ['Kein Kochen', 'Unterwegs']) {
        expect(find.text(pill), findsOneWidget, reason: pill);
      }

      final button = find.byKey(const Key('open-nutrition-button'));
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      for (final label in ['Protein', 'Carbs', 'Fett', '30/150g', '500']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(button, findsOneWidget);
      final rect = tester.getRect(button);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(568));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
    },
  );

  testWidgets('real Dashboard on a normal phone: no overflow', (tester) async {
    await pumpDashboard(tester, size: const Size(390, 844), textScale: 1);
    expect(tester.takeException(), isNull);
    expect(find.text('Essen dinner'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

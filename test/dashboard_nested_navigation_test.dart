import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/widgets/live_dashboard_tiles.dart';
import 'package:savvy/features/today/widgets/macro_donut_card.dart';

import 'support/nested_overrides.dart';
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
}

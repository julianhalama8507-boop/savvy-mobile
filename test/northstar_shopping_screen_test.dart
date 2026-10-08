import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/today/widgets/live_dashboard_tiles.dart';

import 'support/northstar_fixtures.dart';

Future<void> _pump(
  WidgetTester tester,
  FakeNorthstarRepository repo, {
  Widget? home,
  Size size = const Size(390, 800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        northstarShoppingRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: home ?? const NorthstarShoppingScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  late FakeNorthstarRepository repo;

  setUp(() {
    repo =
        FakeNorthstarRepository()
          ..onFetch =
              (scope) async => projectionJson(
                scope: scope.wire,
                total: null,
                complete: false,
                items: [
                  projectionItemJson(
                    key: 'reis:g',
                    name: 'Reis',
                    packages: 2,
                    packageSize: 500,
                    buy: 1000,
                    pricePerUnit: 0.004,
                    totalPrice: 4.0,
                    urgency: 'today',
                  ),
                  projectionItemJson(
                    key: 'milch:ml',
                    name: 'Milch',
                    unit: 'ml',
                    buy: 1000,
                    packageSize: null,
                    packages: null,
                    urgency: 'later',
                    household: true,
                  ),
                ],
              );
  });

  testWidgets('groups rows by backend urgency with buy amount and packages', (
    tester,
  ) async {
    await _pump(tester, repo);
    expect(find.text('Einkauf'), findsOneWidget);
    expect(find.text('HEUTE'), findsOneWidget);
    expect(find.text('SPÄTER'), findsOneWidget);
    expect(find.text('Reis'), findsOneWidget);
    // Human package language: what is bought, not a raw amount next to it.
    expect(find.text('2 × 500 g'), findsOneWidget);
    expect(find.textContaining('1000 g'), findsNothing);
    expect(find.text('Haushalt'), findsNWidgets(2)); // scope label + badge
  });

  testWidgets('an unknown price is "Preis unbekannt", never a zero amount', (
    tester,
  ) async {
    await _pump(tester, repo);
    expect(find.text('Preis unbekannt'), findsOneWidget);
    // An estimate is labelled as one - it is never shown as a paid price.
    expect(find.text('ca. 4,00 €'), findsOneWidget);
    expect(find.text('4,00 €'), findsNothing);
    expect(find.textContaining('0,00'), findsNothing);
    // Incomplete cost: no fabricated total, an honest hint instead.
    expect(find.textContaining('Geschätzt:'), findsNothing);
    expect(find.text('Preis für einige Artikel unbekannt'), findsOneWidget);
  });

  testWidgets('a known total is shown when the backend provides it', (
    tester,
  ) async {
    repo.onFetch =
        (scope) async => projectionJson(
          total: 4.0,
          items: [projectionItemJson(pricePerUnit: 0.008, totalPrice: 4.0)],
        );
    await _pump(tester, repo);
    expect(find.text('Geschätzt: 4,00 €'), findsOneWidget);
  });

  testWidgets('never shows owner or provenance data', (tester) async {
    await _pump(tester, repo);
    expect(find.textContaining('owner'), findsNothing);
    expect(find.textContaining('source'), findsNothing);
    expect(find.textContaining('need-'), findsNothing);
  });

  testWidgets(
    'empty projection is a truthful "Alles da." state, not an error',
    (tester) async {
      repo.onFetch = (scope) async => projectionJson();
      await _pump(tester, repo);
      expect(find.text('Alles da.'), findsOneWidget);
      expect(find.byKey(const Key('northstar-finish-button')), findsNothing);
      expect(find.text('Etwas ist schiefgelaufen'), findsNothing);
    },
  );

  testWidgets('a backend failure shows the error card with retry', (
    tester,
  ) async {
    repo.onFetch = (scope) async => throw serverError();
    await _pump(tester, repo);
    expect(find.text('Etwas ist schiefgelaufen'), findsOneWidget);
  });

  testWidgets('selecting rows enables finish; finishing sends one request', (
    tester,
  ) async {
    await _pump(tester, repo);
    expect(find.byKey(const Key('northstar-finish-button')), findsNothing);

    await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
    await tester.pump();
    expect(find.text('Einkauf abschließen (1)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('northstar-finish-button')));
    await tester.pump();
    await tester.pump();
    expect(repo.finishRequests, hasLength(1));
    expect(repo.finishRequests.single.lines.single.productKey, 'reis');
  });

  testWidgets('a failed finish shows the error and keeps the basket', (
    tester,
  ) async {
    repo.onFinish = (_) async => throw serverError('Konflikt');
    await _pump(tester, repo);
    await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('northstar-finish-button')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Konflikt'), findsOneWidget);
    expect(find.text('Einkauf abschließen (1)'), findsOneWidget);
  });

  testWidgets('scope control switches to the household projection', (
    tester,
  ) async {
    await _pump(tester, repo);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('northstar-scope-control')),
        matching: find.text('Haushalt'),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(repo.fetchedScopes.last.wire, 'household');
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('lays out at 320x568 with text scale $scale', (tester) async {
      await _pump(tester, repo, size: const Size(320, 568), textScale: scale);
      await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the Dashboard tile reads the Northstar projection', (
    tester,
  ) async {
    await _pump(
      tester,
      repo,
      home: const Scaffold(
        body: SizedBox(height: dashboardTileHeight, child: LiveShoppingTile()),
      ),
    );
    expect(find.text('Reis'), findsOneWidget);
    expect(find.text('1000 g'), findsWidgets);
    expect(repo.fetchedScopes, isNotEmpty);
  });
}

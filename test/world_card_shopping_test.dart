import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/design/world_palette.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/shopping/shopping_world_card.dart';
import 'package:savvy/features/shopping/state/shopping_today_consistency.dart';

import 'support/northstar_fixtures.dart';

Map<String, dynamic> _item(
  String key,
  String name,
  String urgency, {
  double? total,
}) => projectionItemJson(
  key: '$key:g',
  name: name,
  urgency: urgency,
  totalPrice: total,
  pricePerUnit: total == null ? null : total / 500,
);

/// 2 today, 1 tomorrow, 4 later: 7 items, so the compact card must cut it off.
final _sevenItems = [
  _item('milch', 'Milch', 'today'),
  _item('eier', 'Eier', 'today'),
  _item('brot', 'Brot', 'tomorrow'),
  _item('reis', 'Reis', 'later', total: 2.5),
  _item('nudeln', 'Nudeln', 'later'),
  _item('mehl', 'Mehl', 'unscheduled'),
  _item('salz', 'Salz', 'later'),
];

FakeNorthstarRepository _repo(List<Map<String, dynamic>> items) =>
    FakeNorthstarRepository()
      ..onFetch =
          (scope) async => projectionJson(
            scope: scope.wire,
            items: items,
            complete: items.every((i) => i['estimated_total_price'] != null),
          );

Future<ProviderContainer> _pumpCard(
  WidgetTester tester,
  FakeNorthstarRepository repo, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      northstarShoppingRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: ShoppingWorldCard(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
  return container;
}

void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

Color _urgencyColor(WidgetTester tester, String projectionKey) =>
    (tester
                .widget<Container>(
                  find.byKey(Key('shopping-urgency-$projectionKey')),
                )
                .decoration!
            as BoxDecoration)
        .color!;

void main() {
  group('compact helpers (pure)', () {
    NorthstarShoppingProjection projection(List<Map<String, dynamic>> items) =>
        NorthstarShoppingProjection.fromJson(projectionJson(items: items));

    test('today count only counts backend "today" items', () {
      expect(shoppingTodayCount(projection(_sevenItems)), 2);
      expect(shoppingTodayCount(projection([])), 0);
    });

    test('today need text is exact, with singular and zero forms', () {
      expect(shoppingTodayNeedText(3), 'Heute benötigt: 3 Zutaten');
      expect(shoppingTodayNeedText(1), 'Heute benötigt: 1 Zutat');
      expect(shoppingTodayNeedText(0), 'Heute benötigt: keine Zutaten');
    });

    test('urgency is never red: today accent, tomorrow primary, rest muted', () {
      expect(
        shoppingUrgencyColor(NorthstarShoppingUrgency.today),
        SavvyWorld.shopping.accent,
      );
      expect(
        shoppingUrgencyColor(NorthstarShoppingUrgency.tomorrow),
        AppColors.textPrimary,
      );
      for (final urgency in NorthstarShoppingUrgency.values) {
        expect(shoppingUrgencyColor(urgency), isNot(AppColors.error));
      }
      // Every urgency has its own icon and a spoken label.
      expect(
        {for (final u in NorthstarShoppingUrgency.values) shoppingUrgencyIcon(u)},
        hasLength(NorthstarShoppingUrgency.values.length),
      );
      expect(
        shoppingUrgencySemantics(NorthstarShoppingUrgency.today),
        'Heute benötigt',
      );
      expect(
        shoppingUrgencyColor(NorthstarShoppingUrgency.later),
        AppColors.textMuted,
      );
      expect(
        shoppingUrgencyColor(NorthstarShoppingUrgency.unscheduled),
        AppColors.textMuted,
      );
    });

    test('top items are the most urgent first, stable, and limited', () {
      final reversed = [..._sevenItems.reversed];
      final top = shoppingTopItems(projection(reversed));
      expect(top, hasLength(5));
      expect(top.take(3).map((i) => i.urgency), [
        NorthstarShoppingUrgency.today,
        NorthstarShoppingUrgency.today,
        NorthstarShoppingUrgency.tomorrow,
      ]);
      expect(shoppingTopItems(projection(_sevenItems), limit: 2), hasLength(2));
    });
  });

  group('Shopping World Card (compact)', () {
    uiTest('shows the real today-required count directly beneath the title', (
      tester,
    ) async {
      await _pumpCard(tester, _repo(_sevenItems));
      final count = find.byKey(const Key('shopping-today-count'));
      expect(find.text('Heute benötigt: 2 Zutaten'), findsOneWidget);
      final title = tester.getRect(find.text('Einkauf'));
      final countRect = tester.getRect(count);
      final firstRow = tester.getRect(
        find.byKey(const Key('shopping-compact-row-milch:g')),
      );
      expect(countRect.top, greaterThanOrEqualTo(title.bottom - 1));
      expect(countRect.bottom, lessThanOrEqualTo(firstRow.top));
    });

    uiTest('urgency is a semantic icon - no red "Heute" text anywhere', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpCard(tester, _repo(_sevenItems));
      final accent = SavvyWorld.shopping.accent;
      expect(_urgencyColor(tester, 'milch:g'), accent);
      expect(_urgencyColor(tester, 'eier:g'), accent);
      expect(_urgencyColor(tester, 'brot:g'), AppColors.textPrimary);
      expect(_urgencyColor(tester, 'reis:g'), AppColors.textMuted);

      // The old text tag is gone; nothing on the card is drawn in error red.
      expect(find.text('Heute'), findsNothing);
      expect(find.text('Morgen'), findsNothing);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect(text.style?.color, isNot(AppColors.error), reason: '${text.data}');
      }
      for (final icon in tester.widgetList<Icon>(find.byType(Icon))) {
        expect(icon.color, isNot(AppColors.error));
      }

      // Never colour alone: an icon per row, with a spoken label.
      final today = tester.widget<Icon>(
        find.byKey(const Key('shopping-urgency-icon-milch:g')),
      );
      expect(today.icon, shoppingUrgencyIcon(NorthstarShoppingUrgency.today));
      expect(today.color, accent);
      expect(find.bySemanticsLabel('Heute benötigt'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Morgen benötigt'), findsOneWidget);
      // The headline count keeps its text and gets the same icon.
      expect(find.byKey(const Key('shopping-today-icon')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('shopping-today-count')))
            .style
            ?.color,
        AppColors.textPrimary,
      );
      handle.dispose();
    });

    uiTest('shows only the top subset, not the full dense list', (
      tester,
    ) async {
      await _pumpCard(tester, _repo(_sevenItems));
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'shopping-compact-row-',
              ),
        ),
        findsNWidgets(shoppingCompactItemLimit),
      );
      expect(find.text('+2 weitere im Vollbild'), findsOneWidget);
      expect(
        find.byType(Checkbox),
        findsNothing,
        reason: 'selection lives in fullscreen',
      );
    });

    uiTest('the old header receipt/capture action is gone', (tester) async {
      await _pumpCard(tester, _repo(_sevenItems));
      expect(find.byKey(const Key('shopping-capture')), findsNothing);
      expect(find.byIcon(Icons.document_scanner_outlined), findsNothing);
      expect(find.byTooltip('Einkauf erfassen'), findsNothing);
      expect(
        find.byKey(const Key('shopping-fullscreen-button')),
        findsOneWidget,
      );
    });

    uiTest(
      'the summary states what is known and keeps unknown prices unknown',
      (tester) async {
        await _pumpCard(tester, _repo(_sevenItems));
        final summary = tester.widget<Text>(
          find.byKey(const Key('shopping-summary')),
        );
        expect(summary.data, contains('7 Artikel offen'));
        expect(summary.data, contains('Preis teils unbekannt'));
        expect(summary.data, isNot(contains('0,00')));
        expect(summary.data, isNot(contains('Geschätzt')));
      },
    );

    uiTest('an empty projection says so honestly', (tester) async {
      await _pumpCard(tester, _repo(const []));
      expect(find.text('Heute benötigt: keine Zutaten'), findsOneWidget);
      expect(find.byKey(const Key('shopping-compact-empty')), findsOneWidget);
      expect(find.text('Aktuell fehlt nichts.'), findsOneWidget);
    });

    uiTest('loading shows a skeleton, a failure a concrete retry', (
      tester,
    ) async {
      var calls = 0;
      final repo =
          FakeNorthstarRepository()
            ..onFetch = (scope) async {
              calls++;
              if (calls == 1) throw StateError('offline');
              return projectionJson(
                scope: scope.wire,
                items: [_item('milch', 'Milch', 'today')],
              );
            };
      await _pumpCard(tester, repo);
      expect(
        find.text('Der Einkauf konnte nicht geladen werden.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('StateError'),
        findsNothing,
        reason: 'no raw exception text',
      );
      await tester.tap(find.text('Erneut versuchen'));
      await tester.pump();
      await tester.pump();
      expect(calls, 2);
      expect(find.text('Heute benötigt: 1 Zutat'), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      uiTest('lays out at 320x568 with text scale $scale', (tester) async {
        await _pumpCard(
          tester,
          _repo(_sevenItems),
          size: const Size(320, 568),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('compact <-> fullscreen', () {
    uiTest(
      'fullscreen exposes the complete list and groups, collapse returns',
      (tester) async {
        await _pumpCard(
          tester,
          _repo(_sevenItems),
          size: const Size(390, 1400),
        );
        await tester.tap(find.byKey(const Key('shopping-fullscreen-button')));
        await tester.pumpAndSettle();

        expect(find.byType(NorthstarShoppingScreen), findsOneWidget);
        expect(find.byType(AppBar), findsNothing);
        for (final item in _sevenItems) {
          expect(
            find.byKey(Key('northstar-row-${item['projection_key']}')),
            findsOneWidget,
            reason: '${item['display_name']}',
          );
        }
        expect(find.text('HEUTE'), findsOneWidget);
        expect(find.text('MORGEN'), findsOneWidget);
        expect(find.text('SPÄTER'), findsOneWidget);
        expect(find.text('OHNE TERMIN'), findsOneWidget);
        expect(
          find.byKey(const Key('northstar-scope-control')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('shopping-capture')), findsNothing);
        expect(find.text('Preis unbekannt'), findsWidgets);

        await tester.tap(find.byKey(const Key('shopping-collapse-button')));
        await tester.pumpAndSettle();
        expect(find.byType(NorthstarShoppingScreen), findsNothing);
        expect(find.byKey(const Key('shopping-world-card')), findsOneWidget);
      },
    );

    uiTest('selection and Finish keep working and show up in the compact card', (
      tester,
    ) async {
      final repo = _repo(_sevenItems);
      await _pumpCard(tester, repo, size: const Size(390, 1400));
      await tester.tap(find.byKey(const Key('shopping-fullscreen-button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('northstar-row-milch:g')));
      await tester.pump();
      expect(find.byKey(const Key('northstar-finish-button')), findsOneWidget);
      expect(find.text('Einkauf abschließen (1)'), findsOneWidget);

      // Same controller state: collapse and read the selection in the compact card.
      await tester.tap(find.byKey(const Key('shopping-collapse-button')));
      await tester.pumpAndSettle();
      final summary = tester.widget<Text>(
        find.byKey(const Key('shopping-summary')),
      );
      expect(summary.data, contains('1 ausgewählt'));

      await tester.tap(find.byKey(const Key('shopping-fullscreen-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(repo.finishRequests, hasLength(1));
      expect(repo.finishRequests.single.lines.single.productKey, 'milch');
    });

    uiTest('the system back gesture pops the fullscreen route safely', (
      tester,
    ) async {
      await _pumpCard(tester, _repo(_sevenItems));
      await tester.tap(find.byKey(const Key('shopping-fullscreen-button')));
      await tester.pumpAndSettle();
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(NorthstarShoppingScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    uiTest('household scope is still reachable in fullscreen', (tester) async {
      final repo = _repo(_sevenItems);
      await _pumpCard(tester, repo, size: const Size(390, 1400));
      await tester.tap(find.byKey(const Key('shopping-fullscreen-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Haushalt'));
      await tester.pump();
      await tester.pump();
      expect(repo.fetchedScopes, contains(NorthstarShoppingScope.household));
    });
  });

  group('Today / Shopping consistency (exposed, not papered over)', () {
    NorthstarShoppingProjection projection(List<Map<String, dynamic>> items) =>
        NorthstarShoppingProjection.fromJson(projectionJson(items: items));

    test(
      'Today reports missing ingredients but Shopping has no needs: mismatch',
      () {
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const ['Reis'],
            projection: projection(const []),
          ),
          isTrue,
        );
      },
    );

    test(
      'no mismatch when Shopping lists needs, nothing is missing, or it has not loaded',
      () {
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const ['Reis'],
            projection: projection([_item('reis', 'Reis', 'today')]),
          ),
          isFalse,
        );
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const [],
            projection: projection(const []),
          ),
          isFalse,
        );
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const ['Reis'],
            projection: null,
          ),
          isFalse,
          reason: 'unknown is never reported as a contradiction',
        );
      },
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/cross_world_refresh.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/shopping/shopping_world_card.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';

import 'support/northstar_fixtures.dart';

/// Build 3 - Shopping speaks human package language and a shopping finish is a
/// PURCHASE: a price the user confirmed reaches Finance, an estimate never does.

NorthstarProjectionItem _item(Map<String, dynamic> json) =>
    NorthstarProjectionItem.fromJson(json);

/// A presence row exactly as the backend sends it: ONE container, no size.
Map<String, dynamic> _pepperJson({String urgency = 'today'}) => {
  ...projectionItemJson(
    key: 'pfeffer:presence',
    name: 'Pfeffer',
    buy: 1,
    unit: 'Stk',
    packageSize: null,
    packages: 1,
    urgency: urgency,
    allocations: [
      {
        'need_id': 'need-pfeffer',
        'owner_id': 7,
        'amount': 0.5,
        'unit': 'ml',
        'presence': true,
      },
    ],
  ),
  'dimension': 'presence',
  'presence_only': true,
  'ingredient_kind': 'spice',
};

class _CountingFinance extends FinanceController {
  static int refreshes = 0;
  static int activationRefreshes = 0;

  @override
  Future<FinanceOverview> build() async => throw StateError('never built');

  @override
  Future<void> refresh() async {
    refreshes++;
  }

  @override
  Future<void> refreshOnActivation() async {
    activationRefreshes++;
  }
}

final _probe = Provider<Ref>((ref) => ref);

Future<ProviderContainer> _pumpScreen(
  WidgetTester tester,
  FakeNorthstarRepository repo, {
  Widget home = const NorthstarShoppingScreen(),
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
        home: home,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

void main() {
  group('human package language (pure)', () {
    test('a confirmed package is worded as packages', () {
      expect(
        shoppingProcurementText(
          _item(projectionItemJson(buy: 500, packageSize: 500, packages: 1)),
        ),
        '1 × 500 g',
      );
      expect(
        shoppingProcurementText(
          _item(projectionItemJson(buy: 1000, packageSize: 500, packages: 2)),
        ),
        '2 × 500 g',
      );
    });

    test('a missing spice is one container - never millilitres', () {
      final pepper = _item(_pepperJson());
      expect(pepper.presenceOnly, isTrue);
      expect(pepper.ingredientKind, 'spice');
      expect(pepper.allocations.single.presence, isTrue);
      expect(shoppingProcurementText(pepper), '1 Packung');
      expect(shoppingProcurementText(pepper), isNot(contains('ml')));
      expect(shoppingNeedText(pepper), isNull);
    });

    test('an unknown package size stays unknown', () {
      final milk = _item(
        projectionItemJson(
          key: 'milch:ml',
          name: 'Milch',
          unit: 'ml',
          buy: 450,
          packageSize: null,
          packages: null,
        ),
      );
      expect(milk.hasConfirmedPackage, isFalse);
      expect(shoppingProcurementText(milk), '450 ml');
      expect(shoppingProcurementText(milk), isNot(contains('×')));
      expect(shoppingNeedText(milk), isNull);
    });

    test('the demand is stated separately and never as a raw decimal', () {
      final pasta = _item({
        ...projectionItemJson(
          key: 'pasta:g',
          name: 'Pasta',
          buy: 500,
          packageSize: 500,
          packages: 1,
        ),
        'required_amount': 449.6,
        'remaining_amount': 449.6,
      });
      expect(shoppingProcurementText(pasta), '1 × 500 g');
      expect(shoppingNeedText(pasta), 'Bedarf 450 g');
      expect(shoppingNeedText(pasta), isNot(contains('449')));

      // An exact package match repeats nothing.
      expect(
        shoppingNeedText(
          _item(projectionItemJson(buy: 500, packageSize: 500, packages: 1)),
        ),
        isNull,
      );
    });

    test('a typed price is parsed strictly', () {
      expect(parseShoppingPrice('3,49'), 3.49);
      expect(parseShoppingPrice(' 3.49 € '), 3.49);
      expect(parseShoppingPrice('3'), 3.0);
      expect(parseShoppingPrice('0'), 0.0);
      for (final bad in [
        '',
        'abc',
        '-1',
        '3,499',
        '1.2.3',
        '3,',
        ',5',
        '1e3',
      ]) {
        expect(parseShoppingPrice(bad), isNull, reason: '"$bad"');
      }
    });
  });

  group('contracts', () {
    test('new projection fields are optional with the documented defaults', () {
      final legacy = _item(projectionItemJson());
      expect(legacy.presenceOnly, isFalse);
      expect(legacy.ingredientKind, isNull);
      expect(legacy.allocations.single.presence, isFalse);
      expect(
        () => _item({...projectionItemJson(), 'presence_only': 'yes'}),
        throwsFormatException,
      );
    });

    test('a finish line carries a price ONLY when the user confirmed one', () {
      final item = _item(
        projectionItemJson(pricePerUnit: 0.004, totalPrice: 2.0),
      );
      final unpriced = NorthstarFinishLine.fromProjectionItem(item).toJson();
      expect(unpriced.containsKey('line_total'), isFalse);
      expect(unpriced['price_per_unit'], isNull);

      final priced =
          NorthstarFinishLine.fromProjectionItem(
            item,
            confirmedLineTotal: 3.5,
          ).toJson();
      expect(priced['line_total'], '3.50');
      // The estimate (2.00) is never what is sent.
      expect(priced['price_per_unit'], isNull);
      expect(priced.values, isNot(contains(2.0)));
    });

    test('a presence row finishes as one container with its need', () {
      final json =
          NorthstarFinishLine.fromProjectionItem(_item(_pepperJson())).toJson();
      expect(json['amount'], 1);
      expect(json['unit'], 'Stk');
      expect(json['allocations'], [
        {'need_id': 'need-pfeffer', 'amount': 0.5},
      ]);
    });

    test('the finish result reports what was really booked', () {
      final booked = NorthstarFinishResult.fromJson(const {
        'inventory_item_ids': [1, 2],
        'fulfilments': <dynamic>[],
        'replayed': false,
        'purchase_id': 'p-1',
        'food_expense_id': 'e-1',
        'food_expense_amount': 3.49,
        'priced_line_count': 1,
        'unpriced_line_count': 1,
      });
      expect(booked.purchaseId, 'p-1');
      expect(booked.foodExpenseAmount, 3.49);
      expect(booked.pricedLineCount, 1);
      expect(booked.unpricedLineCount, 1);

      final unpriced = NorthstarFinishResult.fromJson(const {
        'inventory_item_ids': [1],
        'fulfilments': <dynamic>[],
        'replayed': false,
      });
      expect(unpriced.foodExpenseAmount, isNull, reason: 'never 0');
      expect(unpriced.foodExpenseId, isNull);
    });
  });

  group('controller - confirmed prices', () {
    late FakeNorthstarRepository repo;
    late ProviderContainer container;

    NorthstarShoppingController notifier() =>
        container.read(northstarShoppingControllerProvider.notifier);
    NorthstarShoppingState state() =>
        container.read(northstarShoppingControllerProvider);

    setUp(() async {
      repo =
          FakeNorthstarRepository()
            ..onFetch =
                (scope) async => projectionJson(
                  items: [
                    projectionItemJson(
                      key: 'reis:g',
                      pricePerUnit: 0.004,
                      totalPrice: 2.0,
                    ),
                    projectionItemJson(key: 'milch:ml', name: 'Milch'),
                  ],
                );
      container = ProviderContainer(
        overrides: [
          northstarShoppingRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        ],
      );
      addTearDown(container.dispose);
      container.listen(northstarShoppingControllerProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    });

    test('nothing is priced unless the user says so', () async {
      notifier().toggleSelected('reis:g');
      expect(state().confirmedTotal, isNull);
      expect(await notifier().finish(), isTrue);
      final line = repo.finishRequests.single.lines.single;
      expect(line.lineTotal, isNull, reason: 'the 2,00 € estimate is not paid');
    });

    test('a confirmed price is sent for exactly its row', () async {
      notifier()
        ..toggleSelected('reis:g')
        ..toggleSelected('milch:ml')
        ..setConfirmedTotal('reis:g', 3.489);
      expect(state().confirmedTotals, {'reis:g': 3.49});
      expect(state().confirmedTotal, 3.49);

      expect(await notifier().finish(), isTrue);
      final lines = {
        for (final l in repo.finishRequests.single.lines) l.productKey: l,
      };
      expect(lines['reis']!.lineTotal, 3.49);
      expect(lines['milch']!.lineTotal, isNull);
      // A finished basket leaves nothing behind.
      expect(state().confirmedTotals, isEmpty);
      expect(state().selectedKeys, isEmpty);
    });

    test('a price needs a ticked row, and un-ticking drops it', () {
      notifier().setConfirmedTotal('reis:g', 3.49);
      expect(state().confirmedTotals, isEmpty, reason: 'row is not ticked');

      notifier()
        ..toggleSelected('reis:g')
        ..setConfirmedTotal('reis:g', 3.49)
        ..setConfirmedTotal('reis:g', -1)
        ..setConfirmedTotal('reis:g', double.nan);
      expect(state().confirmedTotals, {'reis:g': 3.49});

      notifier().toggleSelected('reis:g');
      expect(state().confirmedTotals, isEmpty);
      notifier().toggleSelected('reis:g');
      expect(state().confirmedTotals, isEmpty, reason: 'not resurrected');
    });

    test(
      'changing a price is a different checkout (new idempotency key)',
      () async {
        repo.onFinish = (_) async => throw serverError('kaputt');
        notifier()
          ..toggleSelected('reis:g')
          ..setConfirmedTotal('reis:g', 3.49);
        expect(await notifier().finish(), isFalse);
        final first = repo.finishRequests.last.finishKey;

        // Same basket, same price: a retry replays the SAME purchase.
        expect(await notifier().finish(), isFalse);
        expect(repo.finishRequests.last.finishKey, first);

        notifier().setConfirmedTotal('reis:g', 3.99);
        expect(await notifier().finish(), isFalse);
        expect(repo.finishRequests.last.finishKey, isNot(first));
      },
    );

    test('the backend answer is kept for the confirmation', () async {
      repo.onFinish =
          (_) async => {
            'inventory_item_ids': [1],
            'fulfilments': <dynamic>[],
            'replayed': false,
            'purchase_id': 'p-9',
            'food_expense_id': 'e-9',
            'food_expense_amount': 3.49,
            'priced_line_count': 1,
            'unpriced_line_count': 0,
          };
      notifier()
        ..toggleSelected('reis:g')
        ..setConfirmedTotal('reis:g', 3.49);
      expect(await notifier().finish(), isTrue);
      expect(state().lastFinish!.purchaseId, 'p-9');
      expect(state().lastFinish!.foodExpenseAmount, 3.49);
    });
  });

  group('Finance follows the purchase', () {
    setUp(() {
      _CountingFinance.refreshes = 0;
      _CountingFinance.activationRefreshes = 0;
    });

    test('a shopping finish refreshes a resident Finance card', () async {
      final container = ProviderContainer(
        overrides: [
          financeControllerProvider.overrideWith(_CountingFinance.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(financeControllerProvider, (_, _) {});

      await refreshAfterShoppingFinish(container.read(_probe));
      // The non-destructive refresh: a failure keeps the visible overview.
      expect(_CountingFinance.activationRefreshes, 1);
      expect(_CountingFinance.refreshes, 0);
    });

    test('a Finance card nobody opened is not woken', () async {
      final container = ProviderContainer(
        overrides: [
          financeControllerProvider.overrideWith(_CountingFinance.new),
        ],
      );
      addTearDown(container.dispose);
      await refreshAfterShoppingFinish(container.read(_probe));
      expect(container.exists(financeControllerProvider), isFalse);
      expect(_CountingFinance.activationRefreshes, 0);
    });
  });

  group('Shopping screen', () {
    late FakeNorthstarRepository repo;

    setUp(() {
      repo =
          FakeNorthstarRepository()
            ..onFetch =
                (scope) async => projectionJson(
                  items: [
                    {
                      ...projectionItemJson(
                        key: 'pasta:g',
                        name: 'Pasta',
                        buy: 500,
                        packageSize: 500,
                        packages: 1,
                        pricePerUnit: 0.004,
                        totalPrice: 2.0,
                      ),
                      'required_amount': 449.6,
                      'remaining_amount': 449.6,
                    },
                    _pepperJson(),
                  ],
                );
    });

    testWidgets('rows read as packages; no nonsensical amounts', (
      tester,
    ) async {
      await _pumpScreen(tester, repo);
      expect(find.text('1 × 500 g · Bedarf 450 g'), findsOneWidget);
      expect(find.text('1 Packung'), findsOneWidget);
      for (final nonsense in ['449', '0,5 ml', '0.5 ml', '1 Stk']) {
        expect(find.textContaining(nonsense), findsNothing, reason: nonsense);
      }
      // The estimate is visibly an estimate.
      expect(find.text('ca. 2,00 €'), findsOneWidget);
    });

    testWidgets('the compact card uses the same language', (tester) async {
      await _pumpScreen(
        tester,
        repo,
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: ShoppingWorldCard(),
          ),
        ),
      );
      expect(find.text('1 × 500 g'), findsOneWidget);
      expect(find.text('1 Packung'), findsOneWidget);
      expect(find.textContaining('Stk'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('one tap still finishes; without a price nothing is booked', (
      tester,
    ) async {
      await _pumpScreen(tester, repo);
      await tester.tap(find.text('Pasta'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Preise sind optional'), findsOneWidget);
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();

      expect(repo.finishRequests.single.lines.single.lineTotal, isNull);
      expect(find.text('Einkauf abgeschlossen.'), findsOneWidget);
      expect(find.textContaining('Finanzen gebucht'), findsNothing);
    });

    testWidgets('a confirmed price is sent and the booking is reported', (
      tester,
    ) async {
      repo.onFinish =
          (request) async => {
            'inventory_item_ids': [1],
            'fulfilments': <dynamic>[],
            'replayed': false,
            'purchase_id': 'p-1',
            'food_expense_id': 'e-1',
            'food_expense_amount': 3.49,
            'priced_line_count': 1,
            'unpriced_line_count': 0,
          };
      await _pumpScreen(tester, repo);

      // The price control only exists for a ticked row.
      expect(find.byKey(const Key('northstar-price-pasta:g')), findsNothing);
      await tester.tap(find.text('Pasta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('northstar-price-pasta:g')));
      await tester.pumpAndSettle();

      // The field starts EMPTY - the estimate is a labelled hint only.
      final field = tester.widget<TextField>(
        find.byKey(const Key('northstar-price-field')),
      );
      expect(field.controller!.text, isEmpty);
      expect(find.text('Schätzung: 2,00 €'), findsOneWidget);

      // Garbage is rejected with a message, nothing is stored.
      await tester.enterText(
        find.byKey(const Key('northstar-price-field')),
        'viel',
      );
      await tester.tap(find.byKey(const Key('northstar-price-save')));
      await tester.pump();
      expect(find.textContaining('Bitte einen Betrag'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('northstar-price-field')),
        '3,49',
      );
      await tester.tap(find.byKey(const Key('northstar-price-save')));
      await tester.pumpAndSettle();

      expect(find.text('Bezahlt (bestätigt): 3,49 €'), findsOneWidget);
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();

      final line = repo.finishRequests.single.lines.single;
      expect(line.lineTotal, 3.49);
      expect(line.toJson()['line_total'], '3.49');
      expect(
        find.text('Einkauf abgeschlossen. 3,49 € in Finanzen gebucht.'),
        findsOneWidget,
      );
    });

    testWidgets('a confirmed price can be removed again', (tester) async {
      final container = await _pumpScreen(tester, repo);
      await tester.tap(find.text('Pasta'));
      await tester.pumpAndSettle();
      container
          .read(northstarShoppingControllerProvider.notifier)
          .setConfirmedTotal('pasta:g', 3.49);
      await tester.pumpAndSettle();
      expect(find.text('3,49 €'), findsOneWidget);

      await tester.tap(find.byKey(const Key('northstar-price-pasta:g')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('northstar-price-clear')));
      await tester.pumpAndSettle();
      expect(
        container.read(northstarShoppingControllerProvider).confirmedTotals,
        isEmpty,
      );
      expect(find.textContaining('Preise sind optional'), findsOneWidget);
    });

    for (final size in const [Size(320, 568), Size(390, 844)]) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets(
          'ticked rows lay out at ${size.width.toInt()} px, text x$scale',
          (tester) async {
            final container = await _pumpScreen(
              tester,
              repo,
              size: size,
              textScale: scale,
            );
            container.read(northstarShoppingControllerProvider.notifier)
              ..toggleSelected('pasta:g')
              ..toggleSelected('pfeffer:presence')
              ..setConfirmedTotal('pasta:g', 12.99);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}

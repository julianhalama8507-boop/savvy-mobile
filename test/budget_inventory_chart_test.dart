import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';
import 'package:savvy/features/today/widgets/budget_inventory_chart.dart';

InventoryItem _testItem(double amount, double pricePerUnit,
        {Object? priceKnown = true}) =>
    InventoryItem.fromJson({
      'id': 1,
      'workspace_id': 'ws',
      'user_id': 1,
      'item_name': 'Testartikel',
      'category': '📦 Sonstiges',
      'expiration_date': null,
      'amount': amount,
      'price_per_unit': pricePerUnit,
      'icon': '📦',
      'unit': 'Stk',
      'source': 'manual',
      'storage_location': 'pantry',
      'is_meal_prep': false,
      'owner_id': null,
      'owner_name': null,
      'visibility_tag': 'household',
      'price_per_unit_known': priceKnown,
      'storage_location_known': priceKnown,
      'meal_prep_status_known': priceKnown,
    });

/// P1-D correction (2nd pass): `BudgetInventoryChartCard` used to
/// reconstruct a "remaining budget" HISTORY by walking the CURRENT
/// `FinanceStatus.remaining` backward through the real 7-day spend totals.
/// That looked like real history but wasn't: `Workspace.monthly_budget`
/// can change at any time and the backend keeps no historical budget
/// snapshot, so "today's remaining minus last week's spend" does not
/// reliably equal what remaining actually was last week. `SpendingSeries`
/// now derives its data ONLY from `EfficiencyOut.spendingLast7Days` — the
/// one real historical series the backend has — and its constructor
/// (`SpendingSeries.fromDays`) does not even accept a `FinanceOverview` or
/// `FinanceStatus`, so it is structurally impossible for it to read the
/// current budget/remaining state.
///
/// These are pure unit tests against the builder functions directly — no
/// widget pump needed.
void main() {
  List<SpendingDay> days(List<double> totals) {
    final today = DateTime.now();
    return [
      for (var i = totals.length - 1; i >= 0; i--)
        SpendingDay(
          date: today.subtract(Duration(days: i)),
          total: totals[totals.length - 1 - i],
        ),
    ];
  }

  group('SpendingSeries.fromDays — real backend history only', () {
    test(
      'contains exactly the real backend daily spending values, in order',
      () {
        final input = days([5, 0, 20, 3, 7, 0, 15]);
        final series = SpendingSeries.fromDays(input);

        expect(series.days, same(input));
        expect(series.amounts, [5, 0, 20, 3, 7, 0, 15]);
      },
    );

    test('order matches the backend-supplied date order exactly', () {
      final input = days([1, 2, 3, 4, 5, 6, 7]);
      final series = SpendingSeries.fromDays(input);

      for (var i = 0; i < input.length; i++) {
        expect(series.days[i].date, input[i].date);
        expect(series.days[i].total, input[i].total);
      }
    });

    test(
      'non-uniform daily values are preserved unchanged, not smoothed or averaged',
      () {
        final input = days([0, 42.37, 0, 0, 99.99, 1.5, 0]);
        final series = SpendingSeries.fromDays(input);

        expect(series.amounts, [0, 42.37, 0, 0, 99.99, 1.5, 0]);
      },
    );

    test(
      'a real backend zero-filled day is plotted as a true zero, never omitted',
      () {
        final input = days([0, 0, 0, 0, 0, 0, 0]);
        final series = SpendingSeries.fromDays(input);

        expect(series.amounts, List.filled(7, 0.0));
        expect(series.days, hasLength(7));
      },
    );

    test(
      'no synthetic baseline point is ever added — length matches the real input exactly',
      () {
        final input = days([1, 2, 3, 4, 5, 6, 7]);
        final series = SpendingSeries.fromDays(input);

        expect(series.amounts, hasLength(7));
        expect(series.days, hasLength(input.length));
      },
    );

    test(
      'the CURRENT FinanceStatus.remaining cannot contaminate the historical '
      'series — two overviews with the SAME spendingLast7Days but DIFFERENT '
      'current remaining produce an IDENTICAL spending series',
      () {
        final sharedDays = days([5, 0, 20, 3, 7, 0, 15]);

        FinanceOverview overviewWithRemaining(double remaining) =>
            FinanceOverview(
              status: FinanceStatus.fromJson({
                'budget': 400.0,
                'spent': 50.0,
                'remaining': remaining,
                'daily_allowance': 12.0,
              }),
              efficiency: Efficiency(
                consumedEur: 0,
                wastedEur: 0,
                efficiencyPct: 1.0,
                wasteTrackingAvailable: false,
                spendingLast7Days: sharedDays,
              ),
              ledgerStatus: const LedgerStatus(
                currentMemberId: '',
                entries: [],
              ),
            );

        final overviewA = overviewWithRemaining(350.0);
        final overviewB = overviewWithRemaining(
          -120.0,
        ); // wildly different remaining

        final seriesA = SpendingSeries.fromDays(
          overviewA.efficiency.spendingLast7Days,
        );
        final seriesB = SpendingSeries.fromDays(
          overviewB.efficiency.spendingLast7Days,
        );

        expect(seriesA.amounts, seriesB.amounts);
        expect(seriesA.signature, seriesB.signature);
      },
    );

    test(
      'SpendingSeries.fromDays has no way to accept a FinanceStatus/FinanceOverview '
      'at all — a structural guarantee, not just a behavioral one',
      () {
        // This test exists purely to document the guarantee at the type
        // level: SpendingSeries.fromDays(List<SpendingDay>) — if this line
        // compiles, the constructor genuinely cannot read current budget
        // state, because nothing budget/remaining-shaped is ever passed in.
        final series = SpendingSeries.fromDays(days([1, 2, 3, 4, 5, 6, 7]));
        expect(series.amounts, hasLength(7));
      },
    );
  });

  // SPEC-022A.3 correction: liveInventoryValueFromKitchen now returns a
  // truth-aware InventoryValueSummary rather than a bare double -- a blind
  // sum of `InventoryItem.totalValue` (removed) presented UNKNOWN/LEGACY
  // compatibility prices as if they were confirmed money.
  group('liveInventoryValueFromKitchen — truth-aware summary (SPEC-022A.3)',
      () {
    test('inventory not loaded (null) returns null, never a fabricated 0', () {
      expect(liveInventoryValueFromKitchen(null), isNull);
    });

    test(
      'a loaded, genuinely empty inventory returns a real, complete 0.0 '
      '(true zero)',
      () {
        final kitchen = KitchenData(items: const [], radar: const []);
        final summary = liveInventoryValueFromKitchen(kitchen)!;
        expect(summary.confirmedValue, 0.0);
        expect(summary.complete, isTrue);
      },
    );

    test(
      'a loaded, fully-known inventory returns the exact real sum, complete',
      () {
        final kitchen = KitchenData(
          items: [_testItem(2.0, 1.5), _testItem(1.0, 4.0)], // 3.0 + 4.0
          radar: const [],
        );
        final summary = liveInventoryValueFromKitchen(kitchen)!;
        expect(summary.confirmedValue, 7.0);
        expect(summary.complete, isTrue);
      },
    );

    test(
      'an inventory with an unknown-price item returns only the confirmed '
      'subtotal, incomplete -- never folding the unknown item in',
      () {
        final kitchen = KitchenData(
          items: [
            _testItem(2.0, 1.5), // 3.0, known
            _testItem(10.0, 99.0, priceKnown: false), // excluded
          ],
          radar: const [],
        );
        final summary = liveInventoryValueFromKitchen(kitchen)!;
        expect(summary.confirmedValue, 3.0);
        expect(summary.complete, isFalse);
        expect(summary.unknownItemCount, 1);
      },
    );
  });

  group(
    '_WgDebtBadge (via BudgetInventoryChartCard) — ID-based identity, never display text',
    () {
      const julian = 'b3b4b9c2-1111-4a11-9a11-000000000001';
      const alex = 'b3b4b9c2-1111-4a11-9a11-000000000002';
      const mia = 'b3b4b9c2-1111-4a11-9a11-000000000003';

      FinanceOverview overviewWith(List<Map<String, dynamic>> settlements) =>
          FinanceOverview(
            status: FinanceStatus.fromJson(const {
              'budget': 400.0,
              'spent': 0.0,
              'remaining': 400.0,
              'daily_allowance': 13.0,
            }),
            efficiency: Efficiency.fromJson(const {'spending_last_7_days': []}),
            ledgerStatus: LedgerStatus.fromJson({
              'current_member_id': julian,
              'settlements': settlements,
            }),
          );

      Future<void> pumpCard(WidgetTester tester, FinanceOverview overview) {
        return tester.pumpWidget(
          ProviderScope(
            overrides: [
              financeControllerProvider.overrideWith(
                () => _FakeFinanceController(overview),
              ),
              inventoryControllerProvider.overrideWith(
                _FakeInventoryController.new,
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(body: BudgetInventoryChartCard()),
            ),
          ),
        );
      }

      testWidgets(
        'no relevant open balance -> "WG ausgeglichen" (true zero, not merely "not debtor")',
        (tester) async {
          // A settlement between two OTHER members must contribute exactly
          // zero to Julian's badge — never counted as "owed to me" just
          // because Julian isn't the debtor.
          await pumpCard(
            tester,
            overviewWith([
              {
                'from_member_id': alex,
                'to_member_id': mia,
                'from_name': 'Alex',
                'to_name': 'Mia',
                'amount': 100.0,
              },
            ]),
          );
          await tester.pumpAndSettle();

          expect(find.text('WG ausgeglichen'), findsOneWidget);
        },
      );

      testWidgets(
        'current user is creditor -> positive badge, exact amount, real display names ignored',
        (tester) async {
          await pumpCard(
            tester,
            overviewWith([
              {
                'from_member_id': alex,
                'to_member_id': julian,
                // A different member's display name is literally "Du" — this
                // must NOT be read as identity. Only from_member_id/
                // to_member_id decide who owes whom.
                'from_name': 'Du',
                'to_name': 'Julian',
                'amount': 30.0,
              },
            ]),
          );
          await tester.pumpAndSettle();

          expect(find.text('WG: +30.00 €'), findsOneWidget);
        },
      );

      testWidgets('current user is debtor -> negative badge, exact amount', (
        tester,
      ) async {
        await pumpCard(
          tester,
          overviewWith([
            {
              'from_member_id': julian,
              'to_member_id': alex,
              'from_name': 'Julian',
              'to_name': 'Alex',
              'amount': 10.0,
            },
          ]),
        );
        await tester.pumpAndSettle();

        expect(find.text('WG: −10.00 €'), findsOneWidget);
      });

      testWidgets(
        'multiple settlements aggregate correctly, including a third-party entry',
        (tester) async {
          await pumpCard(
            tester,
            overviewWith([
              // Julian owes Alex 10.
              {
                'from_member_id': julian,
                'to_member_id': alex,
                'from_name': 'Julian',
                'to_name': 'Alex',
                'amount': 10.0,
              },
              // Mia owes Julian 30.
              {
                'from_member_id': mia,
                'to_member_id': julian,
                'from_name': 'Mia',
                'to_name': 'Julian',
                'amount': 30.0,
              },
              // Alex owes Mia 100 — involves neither party being Julian.
              {
                'from_member_id': alex,
                'to_member_id': mia,
                'from_name': 'Alex',
                'to_name': 'Mia',
                'amount': 100.0,
              },
            ]),
          );
          await tester.pumpAndSettle();

          // -10 + 30 = +20. The Alex<->Mia entry contributes zero.
          expect(find.text('WG: +20.00 €'), findsOneWidget);
        },
      );
    },
  );
}

class _FakeFinanceController extends FinanceController {
  _FakeFinanceController(this._overview);

  final FinanceOverview _overview;

  @override
  Future<FinanceOverview> build() async => _overview;
}

class _FakeInventoryController extends InventoryController {
  @override
  Future<KitchenData> build() async => KitchenData(items: [], radar: []);
}

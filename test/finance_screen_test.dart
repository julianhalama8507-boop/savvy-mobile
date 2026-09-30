import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/finance/finance_screen.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';

/// P1-D correction: the Finance screen used to render the retired
/// "Asset vs. Consumption" concept via `ConsumptionAssetGauge` and an
/// "Asset-Einkäufe (Monat)" stat card, both backed by `FinanceStatus`
/// fields the current backend never sends. `ConsumptionAssetGauge` no
/// longer exists as a class at all (the file was deleted), so this is
/// already a compile-time guarantee — this test additionally proves the
/// rendered screen carries no trace of the retired copy/concept, and that
/// the replacement "Ausgegeben (Monat)" card renders the real,
/// backend-authoritative `FinanceStatus.spent` figure instead.
class _FakeFinanceController extends FinanceController {
  @override
  Future<FinanceOverview> build() async => FinanceOverview(
    status: FinanceStatus.fromJson(const {
      'budget': 400.0,
      'spent': 87.5,
      'remaining': 312.5,
      'daily_allowance': 12.0,
    }),
    efficiency: const Efficiency(
      consumedEur: 0,
      wastedEur: 0,
      efficiencyPct: 1.0,
      wasteTrackingAvailable: false,
      spendingLast7Days: [],
    ),
    ledgerStatus: const LedgerStatus(currentMemberId: '', entries: []),
  );
}

void main() {
  Future<void> pumpFinanceScreen(WidgetTester tester) {
    return tester.pumpWidget(
      ProviderScope(
        overrides: [
          financeControllerProvider.overrideWith(_FakeFinanceController.new),
          expenseHistoryProvider.overrideWith((ref) async => <Expense>[]),
        ],
        child: const MaterialApp(home: FinanceScreen()),
      ),
    );
  }

  testWidgets(
    'renders the real "Ausgegeben (Monat)" card using FinanceStatus.spent',
    (tester) async {
      await pumpFinanceScreen(tester);
      await tester.pumpAndSettle();

      expect(find.text('Ausgegeben (Monat)'), findsOneWidget);
      expect(find.text('87.50 €'), findsOneWidget);
    },
  );

  testWidgets('never renders the retired Asset-Einkäufe stat or its copy', (
    tester,
  ) async {
    await pumpFinanceScreen(tester);
    await tester.pumpAndSettle();

    expect(find.textContaining('Asset-Einkäufe'), findsNothing);
  });

  testWidgets(
    'still renders the untouched "Pro Tag übrig" card using dailyAllowance',
    (tester) async {
      await pumpFinanceScreen(tester);
      await tester.pumpAndSettle();

      expect(find.text('Pro Tag übrig'), findsOneWidget);
      expect(find.text('12.00 €'), findsOneWidget);
    },
  );
}

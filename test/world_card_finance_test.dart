import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/finance_screen.dart';
import 'package:savvy/features/finance/finance_world_card.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/widgets/expense_history_card.dart';
import 'package:savvy/features/finance/widgets/waste_efficiency_meter.dart';
import 'package:savvy/features/finance/widgets/wg_ledger_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'support/fake_availability_controller.dart';

class _FakeFinanceRepository implements FinanceRepository {
  List<Expense> expenses = [];
  int statusFetches = 0;
  final List<String> deletedIds = [];
  Object? statusError;
  double spent = 40;
  bool openDebt = true;

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    statusFetches++;
    final err = statusError;
    if (err != null) throw err;
    return FinanceStatus.fromJson({
      'budget': 400.0,
      'spent': spent,
      'remaining': 400 - spent,
      'daily_allowance': 10.0,
    });
  }

  @override
  Future<Efficiency> fetchEfficiency(String workspaceId) async =>
      const Efficiency(
        consumedEur: 0,
        wastedEur: 0,
        efficiencyPct: 1,
        wasteTrackingAvailable: false,
        spendingLast7Days: [],
      );

  @override
  Future<LedgerStatus> fetchLedger(String workspaceId) async =>
      LedgerStatus.fromJson({
        'current_member_id': 'me',
        'settlements':
            openDebt
                ? [
                  {
                    'from_member_id': 'me',
                    'to_member_id': 'max',
                    'from_name': 'Julian',
                    'to_name': 'Max',
                    'amount': 20.0,
                  },
                ]
                : [],
      });

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async =>
      List.of(expenses);

  @override
  Future<void> deleteExpense(String workspaceId, String expenseId) async {
    deletedIds.add(expenseId);
    final gone = expenses.firstWhere((e) => e.id == expenseId);
    expenses.removeWhere((e) => e.id == expenseId);
    spent -= gone.amount;
    openDebt = false;
  }

  @override
  Future<LedgerStatus> settle(String workspaceId, LedgerEntry entry) =>
      throw UnimplementedError();

  @override
  Future<void> updateBudget(String workspaceId, double monthlyBudget) =>
      throw UnimplementedError();

  @override
  Future<Expense> createExpense(
    String workspaceId, {
    required double amount,
    required String description,
    String? category,
    DateTime? occurredAt,
    String? payerMemberId,
    ExpenseSplitInput? split,
    String? idempotencyKey,
  }) => throw UnimplementedError();
}

class _SessionStub extends SessionController {
  @override
  Future<SessionData?> build() async => const SessionData(
    userId: 1,
    email: 'julian@example.com',
    displayName: 'Julian',
    workspaceId: 'ws-1',
    workspaces: [],
    accessToken: 'a',
    refreshToken: 'r',
  );
}

Expense _expense(String id, String description, double amount) => Expense(
  id: id,
  workspaceId: 'ws-1',
  ownerId: 1,
  payerMemberId: 'me',
  amount: amount,
  occurredAt: DateTime(2026, 9, 28),
  description: description,
  category: null,
  split: null,
);

Future<(ProviderContainer, _FakeFinanceRepository)> _pumpCard(
  WidgetTester tester,
  _FakeFinanceRepository repo, {
  Size size = const Size(390, 1000),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      financeRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      activeUserIdProvider.overrideWithValue(1),
      sessionControllerProvider.overrideWith(_SessionStub.new),
      todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
      availabilityControllerProvider.overrideWith(
        FakeAvailabilityController.new,
      ),
      apiClientProvider.overrideWithValue(
        ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
      ),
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
          body: Padding(padding: EdgeInsets.all(16), child: FinanceWorldCard()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container, repo);
}

void main() {
  group('Finance World Card (compact)', () {
    testWidgets('is a small summary, not the old complete Finance dashboard', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _FakeFinanceRepository()..expenses = [_expense('e1', 'REWE', 40)],
      );
      expect(find.byType(WgLedgerCard), findsNothing);
      expect(find.byType(WasteEfficiencyMeter), findsNothing);
      expect(find.byType(ExpenseHistoryCard), findsNothing);
      expect(find.text('Pro Tag übrig'), findsNothing);
      expect(find.text('Ausgegeben (Monat)'), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('MONATSBUDGET'), findsOneWidget);
    });

    testWidgets('its summary comes from the current FinanceOverview', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _FakeFinanceRepository()..expenses = [_expense('e1', 'REWE', 40)],
      );
      expect(find.text('360.00 €'), findsOneWidget);
      expect(find.text('übrig von 400.00 €'), findsOneWidget);
      expect(find.text('40.00 € ausgegeben (Monat)'), findsOneWidget);
      expect(find.text('1 offener Ausgleich im Haushalt'), findsOneWidget);
      // One recent movement.
      expect(find.text('REWE'), findsOneWidget);
      expect(find.text('40.00 €'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('finance-remaining')))
            .style
            ?.color,
        AppColors.success,
      );
    });

    testWidgets('overspend is shown in the error colour', (tester) async {
      await _pumpCard(tester, _FakeFinanceRepository()..spent = 450);
      expect(find.text('-50.00 €'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('finance-remaining')))
            .style
            ?.color,
        AppColors.error,
      );
    });

    testWidgets('no open obligation and no expense are stated honestly', (
      tester,
    ) async {
      await _pumpCard(tester, _FakeFinanceRepository()..openDebt = false);
      expect(find.byKey(const Key('finance-obligations')), findsNothing);
      expect(find.byKey(const Key('finance-no-movement')), findsOneWidget);
    });

    testWidgets('Add Expense is reachable from the compact card', (
      tester,
    ) async {
      await _pumpCard(tester, _FakeFinanceRepository());
      expect(
        find.byKey(const Key('finance-add-expense-button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('finance-add-expense-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(BottomSheet), findsOneWidget);
    });

    testWidgets('no administrative icons live on the Finance card', (
      tester,
    ) async {
      await _pumpCard(tester, _FakeFinanceRepository());
      for (final tip in [
        'Einstellungen',
        'Profil',
        'Haushalt / WG verwalten',
        'Abmelden',
        'Test-Reset (nur Debug)',
      ]) {
        expect(find.byTooltip(tip), findsNothing, reason: tip);
      }
    });

    testWidgets('a failed load offers a concrete retry without raw errors', (
      tester,
    ) async {
      final repo = _FakeFinanceRepository()..statusError = StateError('boom');
      await _pumpCard(tester, repo);
      expect(
        find.text('Die Finanzen konnten nicht geladen werden.'),
        findsOneWidget,
      );
      expect(find.textContaining('boom'), findsNothing);
      repo.statusError = null;
      await tester.tap(find.text('Erneut versuchen'));
      await tester.pumpAndSettle();
      expect(find.text('360.00 €'), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('lays out at 320x568 with text scale $scale', (tester) async {
        await _pumpCard(
          tester,
          _FakeFinanceRepository()
            ..expenses = [_expense('e1', 'REWE Wocheneinkauf', 40)],
          size: const Size(320, 568),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('finance-add-expense-button')),
          findsOneWidget,
        );
      });
    }
  });

  group('compact <-> fullscreen', () {
    Future<void> openFullscreen(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('finance-fullscreen-button')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'fullscreen keeps history, WG ledger, budget detail and efficiency',
      (tester) async {
        await _pumpCard(
          tester,
          _FakeFinanceRepository()..expenses = [_expense('e1', 'REWE', 40)],
          size: const Size(390, 1800),
        );
        await openFullscreen(tester);

        expect(find.byType(FinanceScreen), findsOneWidget);
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(WgLedgerCard), findsOneWidget);
        expect(find.byType(WasteEfficiencyMeter), findsOneWidget);
        expect(find.byType(ExpenseHistoryCard), findsOneWidget);
        expect(find.text('Pro Tag übrig'), findsOneWidget);
        expect(find.text('Ausgegeben (Monat)'), findsOneWidget);
        expect(find.text('Als bezahlt markieren'), findsOneWidget);
        expect(
          find.byKey(const Key('finance-add-expense-fab')),
          findsOneWidget,
        );
      },
    );

    testWidgets('Finance exposes no admin icons in fullscreen either', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _FakeFinanceRepository(),
        size: const Size(390, 1800),
      );
      await openFullscreen(tester);
      for (final tip in [
        'Einstellungen',
        'Profil',
        'Haushalt / WG verwalten',
        'Abmelden',
        'Test-Reset (nur Debug)',
      ]) {
        expect(find.byTooltip(tip), findsNothing, reason: tip);
      }
      expect(find.byTooltip('Verkleinern'), findsOneWidget);
    });

    testWidgets('delete/reversal still refreshes everything it touched', (
      tester,
    ) async {
      final repo =
          _FakeFinanceRepository()..expenses = [_expense('e1', 'REWE', 40)];
      await _pumpCard(tester, repo, size: const Size(390, 1800));
      await openFullscreen(tester);

      await tester.tap(find.byTooltip('Ausgabe löschen'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Ausgabe löschen'));
      await tester.pumpAndSettle();

      expect(repo.deletedIds, ['e1']);
      expect(
        find.text('400.00 €'),
        findsWidgets,
        reason: 'budget re-fetched: nothing left spent',
      );
      expect(find.byType(WgLedgerCard), findsOneWidget);
    });

    testWidgets('pull-to-refresh still runs the real finance refresh', (
      tester,
    ) async {
      final repo = _FakeFinanceRepository();
      await _pumpCard(tester, repo, size: const Size(390, 700));
      await openFullscreen(tester);
      final before = repo.statusFetches;

      await tester.drag(
        find.descendant(
          of: find.byType(RefreshIndicator),
          matching: find.byType(ListView),
        ),
        const Offset(0, 600),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(repo.statusFetches, greaterThan(before));
    });

    testWidgets('collapse and the system back gesture both return safely', (
      tester,
    ) async {
      await _pumpCard(tester, _FakeFinanceRepository());
      await openFullscreen(tester);
      await tester.tap(find.byKey(const Key('finance-collapse-button')));
      await tester.pumpAndSettle();
      expect(find.byType(FinanceScreen), findsNothing);

      await openFullscreen(tester);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(FinanceScreen), findsNothing);
      expect(find.byKey(const Key('finance-world-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

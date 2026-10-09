import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/finance/widgets/expense_history_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'support/fake_availability_controller.dart';

/// Expense history + safe correction ("Ausgabe löschen"): the card lists the
/// month's expenses, offers delete only for the creator, confirms first, and
/// afterwards EVERYTHING the expense touched is re-fetched (history, status
/// = spent/remaining, ledger = open settlements). Deletion goes through the
/// backend's existing reversal endpoint; nothing else is ever deleted.

class _FakeFinanceRepository implements FinanceRepository {
  List<Expense> expenses = [];
  int statusFetches = 0;
  int ledgerFetches = 0;
  int expenseFetches = 0;
  final List<String> deletedIds = [];
  Object? deleteError;

  /// Mimics the backend: a successful delete reverses the ledger effect.
  double spent = 40;
  double openDebt = 20;

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    statusFetches++;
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
  Future<LedgerStatus> fetchLedger(String workspaceId) async {
    ledgerFetches++;
    return LedgerStatus.fromJson({
      'current_member_id': 'me',
      'settlements':
          openDebt > 0
              ? [
                {
                  'from_member_id': 'me',
                  'to_member_id': 'max',
                  'from_name': 'Julian',
                  'to_name': 'Max',
                  'amount': openDebt,
                },
              ]
              : [],
    });
  }

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async {
    expenseFetches++;
    return List.of(expenses);
  }

  @override
  Future<void> deleteExpense(String workspaceId, String expenseId) async {
    final err = deleteError;
    if (err != null) throw err;
    deletedIds.add(expenseId);
    final gone = expenses.firstWhere((e) => e.id == expenseId);
    expenses.removeWhere((e) => e.id == expenseId);
    spent -= gone.amount;
    openDebt = 0;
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

Expense _expense(
  String id,
  String description,
  double amount, {
  int ownerId = 1,
  bool shared = true,
}) => Expense(
  id: id,
  workspaceId: 'ws-1',
  ownerId: ownerId,
  payerMemberId: 'me',
  amount: amount,
  occurredAt: DateTime(2026, 9, 28),
  description: description,
  category: null,
  split:
      shared
          ? const ExpenseSplit(
            mode: 'equal',
            shares: [
              ExpenseSplitShare(memberId: 'me', amount: 20),
              ExpenseSplitShare(memberId: 'max', amount: 20),
            ],
          )
          : null,
);

Future<(ProviderContainer, _FakeFinanceRepository)> _pump(
  WidgetTester tester,
  List<Expense> expenses,
) async {
  final repo = _FakeFinanceRepository()..expenses = expenses;
  final container = ProviderContainer(
    overrides: [
      financeRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      sessionControllerProvider.overrideWith(_SessionStub.new),
      todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
      availabilityControllerProvider.overrideWith(
        FakeAvailabilityController.new,
      ),
      // The OTHER domains syncAllDomains refreshes fail fast on a refused
      // port and are swallowed by their own AsyncValue.guard.
      apiClientProvider.overrideWithValue(
        ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
      ),
    ],
  );
  addTearDown(container.dispose);
  // The Finance screen keeps this alive in production.
  container.listen(financeControllerProvider, (_, _) {});
  await container.read(financeControllerProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ExpenseHistoryCard()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container, repo);
}

void main() {
  testWidgets('lists the month with description, amount, date and split '
      'summary; delete only on the creator\'s own rows', (tester) async {
    await _pump(tester, [
      _expense('e1', 'REWE Wocheneinkauf', 40),
      _expense('e2', 'Max\' Getränke', 12.5, ownerId: 2, shared: false),
    ]);

    expect(find.text('REWE Wocheneinkauf'), findsOneWidget);
    expect(find.text('40,00 €'), findsOneWidget);
    expect(find.text('28.09. · Geteilt (2)'), findsOneWidget);
    expect(find.text('Max\' Getränke'), findsOneWidget);
    expect(find.text('28.09. · Persönlich'), findsOneWidget);
    // Exactly one delete action: the row this user recorded.
    expect(find.byTooltip('Ausgabe löschen'), findsOneWidget);
  });

  testWidgets('empty month is a calm empty state', (tester) async {
    await _pump(tester, []);
    expect(
      find.text('In diesem Monat wurde noch keine Ausgabe erfasst.'),
      findsOneWidget,
    );
  });

  testWidgets('cancelling the confirmation deletes nothing', (tester) async {
    final (_, repo) = await _pump(tester, [_expense('e1', 'REWE', 40)]);

    await tester.tap(find.byTooltip('Ausgabe löschen'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('wird entfernt und ihre WG-Abrechnung rückgängig'),
      findsOneWidget,
    );
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    expect(repo.deletedIds, isEmpty);
    expect(find.text('REWE'), findsOneWidget);
  });

  testWidgets('a confirmed delete removes the row and re-fetches history, '
      'status (spent) and the ledger — no stale UI', (tester) async {
    final (container, repo) = await _pump(tester, [_expense('e1', 'REWE', 40)]);
    final statusBefore = repo.statusFetches;
    final ledgerBefore = repo.ledgerFetches;
    final expensesBefore = repo.expenseFetches;

    await tester.tap(find.byTooltip('Ausgabe löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ausgabe löschen'));
    await tester.pumpAndSettle();

    expect(repo.deletedIds, ['e1']);
    expect(find.text('REWE'), findsNothing);
    expect(find.text('Ausgabe gelöscht.'), findsOneWidget);
    expect(repo.statusFetches, greaterThan(statusBefore));
    expect(repo.ledgerFetches, greaterThan(ledgerBefore));
    expect(repo.expenseFetches, greaterThan(expensesBefore));

    final overview = container.read(financeControllerProvider).requireValue;
    expect(overview.status.spent, 0);
    expect(overview.myOpenSettlements, isEmpty);
  });

  testWidgets('a 403 surfaces the backend message and leaves the list intact', (
    tester,
  ) async {
    final (_, repo) = await _pump(tester, [_expense('e1', 'REWE', 40)]);
    repo.deleteError = const ApiException(
      message: 'Nur wer die Ausgabe erfasst hat, kann sie löschen.',
      statusCode: 403,
    );

    await tester.tap(find.byTooltip('Ausgabe löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ausgabe löschen'));
    await tester.pumpAndSettle();

    expect(
      find.text('Nur wer die Ausgabe erfasst hat, kann sie löschen.'),
      findsOneWidget,
    );
    expect(find.text('REWE'), findsOneWidget);
  });

  testWidgets('a 404 (already deleted) is a calm message and the row '
      'disappears after the refresh', (tester) async {
    final (_, repo) = await _pump(tester, [_expense('e1', 'REWE', 40)]);
    repo.deleteError = const ApiException(
      message: 'Ausgabe nicht gefunden.',
      statusCode: 404,
    );
    // The expense is really gone server-side already.
    repo.expenses.clear();

    await tester.tap(find.byTooltip('Ausgabe löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ausgabe löschen'));
    await tester.pumpAndSettle();

    expect(find.text('Diese Ausgabe existiert nicht mehr.'), findsOneWidget);
    expect(find.text('REWE'), findsNothing);
  });

  test('Expense.fromJson keeps the creator identity (owner_id)', () {
    final e = Expense.fromJson({
      'id': 'e',
      'workspace_id': 'w',
      'owner_id': 7,
      'payer_member_id': null,
      'amount': 5,
      'occurred_at': '2026-09-01',
      'description': 'x',
      'category': null,
      'split': null,
    });
    expect(e.ownerId, 7);
  });
}

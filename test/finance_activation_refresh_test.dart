import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';

/// The five worlds live in a kept-alive PageView, so returning to Finance does
/// not rebuild its controller. Re-entering Finance must refresh the canonical
/// state ONCE (overview, ledger and expense history together) — never on
/// ordinary rebuilds, never in a loop.
class _Repo implements FinanceRepository {
  int statusFetches = 0;
  int ledgerFetches = 0;
  int expenseFetches = 0;
  double spent = 0;
  List<Expense> expenses = [];
  Object? failStatus;

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    statusFetches++;
    final err = failStatus;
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
  Future<LedgerStatus> fetchLedger(String workspaceId) async {
    ledgerFetches++;
    return LedgerStatus.fromJson({
      'current_member_id': 'me',
      'settlements': <Object>[],
    });
  }

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async {
    expenseFetches++;
    return List.of(expenses);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Expense _expense(String id, double amount) => Expense.fromJson({
  'id': id,
  'workspace_id': 'ws-1',
  'payer_member_id': 'me',
  'amount': amount,
  'occurred_at': '2026-09-30T10:00:00',
  'description': 'Drogerie Test',
  'category': null,
  'owner_id': 1,
  'split': null,
});

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

class _Harness {
  _Harness(this.repo) {
    container = ProviderContainer(
      overrides: [
        financeRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
    );
    // What RootShell does: keep the activation listener alive.
    container.listen(financeActivationRefreshProvider, (_, _) {});
  }

  final _Repo repo;
  late final ProviderContainer container;

  void dispose() => container.dispose();

  /// What FinanceScreen does once built: hold the controller + history.
  void mountFinanceScreen() {
    container.listen(financeControllerProvider, (_, _) {});
    container.listen(expenseHistoryProvider, (_, _) {});
  }

  void goTo(SavvyTab tab) =>
      container.read(selectedTabProvider.notifier).select(tab);

  FinanceOverview? get overview =>
      container.read(financeControllerProvider).valueOrNull;
  List<Expense>? get history =>
      container.read(expenseHistoryProvider).valueOrNull;
}

void main() {
  _directRefreshFailureTests();
  test('first entry loads once — activation adds no second fetch', () async {
    final h = _Harness(_Repo());
    addTearDown(h.dispose);

    // Finance page not built yet: switching to it triggers nothing itself.
    h.goTo(SavvyTab.finance);
    await _settle();
    expect(h.repo.statusFetches, 0);

    // Its own first build is the one and only initial load.
    h.mountFinanceScreen();
    await _settle();
    expect(h.repo.statusFetches, 1);
    expect(h.repo.ledgerFetches, 1);
    expect(h.repo.expenseFetches, 1);
  });

  test(
    'leave → change elsewhere → return refreshes ONCE and all parts agree',
    () async {
      final repo = _Repo();
      final h = _Harness(repo);
      addTearDown(h.dispose);
      h.goTo(SavvyTab.finance);
      h.mountFinanceScreen();
      await _settle();
      expect(h.overview!.status.spent, 0);
      expect(h.history, isEmpty);

      h.goTo(SavvyTab.shopping);
      await _settle();
      // Another device records a 12.50 expense.
      repo
        ..spent = 12.5
        ..expenses = [_expense('e1', 12.5)];
      expect(repo.statusFetches, 1, reason: 'nothing refetches while away');

      h.goTo(SavvyTab.finance);
      await _settle();

      expect(repo.statusFetches, 2);
      expect(repo.ledgerFetches, 2);
      expect(repo.expenseFetches, 2);
      expect(h.overview!.status.spent, 12.5);
      expect(h.overview!.status.remaining, 387.5);
      expect(h.history!.single.amount, 12.5);
    },
  );

  test(
    'every re-entry refreshes exactly once; staying on Finance never does',
    () async {
      final repo = _Repo();
      final h = _Harness(repo);
      addTearDown(h.dispose);
      h.goTo(SavvyTab.finance);
      h.mountFinanceScreen();
      await _settle();

      // Re-selecting the already-active tab (rebuilds, repeated taps): no-ops.
      for (var i = 0; i < 5; i++) {
        h.goTo(SavvyTab.finance);
      }
      await _settle();
      expect(repo.statusFetches, 1);

      h.goTo(SavvyTab.dashboard);
      h.goTo(SavvyTab.finance);
      await _settle();
      expect(repo.statusFetches, 2);

      // A swipe through intermediate worlds that settles on Finance is still
      // one activation.
      h.goTo(SavvyTab.shopping);
      h.goTo(SavvyTab.finance);
      await _settle();
      expect(repo.statusFetches, 3);
      expect(repo.expenseFetches, 3);
    },
  );

  test('a failed re-entry refresh keeps the last good data visible', () async {
    final repo = _Repo()..spent = 5;
    final h = _Harness(repo);
    addTearDown(h.dispose);
    h.goTo(SavvyTab.finance);
    h.mountFinanceScreen();
    await _settle();

    h.goTo(SavvyTab.dashboard);
    repo.failStatus = Exception('offline');
    h.goTo(SavvyTab.finance);
    await _settle();

    final state = h.container.read(financeControllerProvider);
    expect(state.hasError, isFalse, reason: 'a usable screen is never blanked');
    expect(state.valueOrNull!.status.spent, 5);

    // Recovery: the next activation (or pull-to-refresh) loads fresh data.
    repo
      ..failStatus = null
      ..spent = 9;
    h.goTo(SavvyTab.dashboard);
    h.goTo(SavvyTab.finance);
    await _settle();
    expect(h.overview!.status.spent, 9);
  });

  test('manual pull-to-refresh keeps working', () async {
    final repo = _Repo();
    final h = _Harness(repo);
    addTearDown(h.dispose);
    h.goTo(SavvyTab.finance);
    h.mountFinanceScreen();
    await _settle();

    repo.spent = 3;
    await h.container.read(financeControllerProvider.notifier).refresh();
    await _settle();
    expect(h.overview!.status.spent, 3);
    expect(repo.statusFetches, 2);
    expect(repo.expenseFetches, 2);
  });

  test('other worlds never trigger a Finance refresh', () async {
    final repo = _Repo();
    final h = _Harness(repo);
    addTearDown(h.dispose);
    h.goTo(SavvyTab.finance);
    h.mountFinanceScreen();
    await _settle();

    for (final tab in [SavvyTab.shopping, SavvyTab.dashboard]) {
      h.goTo(tab);
    }
    await _settle();
    expect(repo.statusFetches, 1);
  });
}

void _directRefreshFailureTests() {
  test(
    'a failed direct refresh() (pull / domain sync) keeps the last good overview',
    () async {
      final repo = _Repo()..spent = 5;
      final h = _Harness(repo);
      addTearDown(h.dispose);
      h.mountFinanceScreen();
      await _settle();
      expect(h.overview!.status.spent, 5);

      repo.failStatus = StateError('offline');
      await h.container.read(financeControllerProvider.notifier).refresh();

      expect(
        h.overview,
        isNotNull,
        reason: 'the visible numbers are not erased',
      );
      expect(h.overview!.status.spent, 5);
      expect(h.container.read(financeControllerProvider).hasError, isTrue);

      // Recovery: the next refresh replaces it with fresh data.
      repo
        ..failStatus = null
        ..spent = 9;
      await h.container.read(financeControllerProvider.notifier).refresh();
      expect(h.overview!.status.spent, 9);
      expect(h.container.read(financeControllerProvider).hasError, isFalse);
    },
  );
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';

/// B4-12/B4-13: a refresh that is requested while another Finance load is
/// still in flight (for example by a just-finished shopping trip) must not be
/// dropped - the in-flight load may have read BEFORE the purchase was booked.
class _GatedRepo implements FinanceRepository {
  double spent = 0;
  int statusFetches = 0;
  final List<Completer<void>> gates = [];

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    statusFetches++;
    final snapshot = spent; // what the server said when THIS request was made
    if (gates.isNotEmpty) await gates.removeAt(0).future;
    return FinanceStatus.fromJson({
      'budget': 400.0,
      'spent': snapshot,
      'remaining': 400 - snapshot,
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
        'settlements': <Object>[],
      });

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  test('a refresh requested during an in-flight load is not lost', () async {
    final repo = _GatedRepo();
    final container = ProviderContainer(
      overrides: [
        financeRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
    );
    addTearDown(container.dispose);
    container.listen(financeControllerProvider, (_, _) {});
    container.listen(expenseHistoryProvider, (_, _) {});
    await _settle();
    expect(container.read(financeControllerProvider).value!.status.spent, 0);

    final controller = container.read(financeControllerProvider.notifier);
    final gate = Completer<void>();
    repo.gates.add(gate);
    final inFlight = controller.refreshOnActivation(); // reads spent == 0
    await _settle();

    // The shopping trip is booked on the server while that load is running...
    repo.spent = 12.5;
    // ...and its own post-finish refresh arrives now. It must not vanish.
    final second = controller.refreshOnActivation();
    gate.complete();
    await Future.wait([inFlight, second]);
    await _settle();

    expect(
      container.read(financeControllerProvider).value!.status.spent,
      12.5,
      reason: 'the booked expense must reach the budget display',
    );
  });

  test('a refresh requested during the INITIAL load is not lost', () async {
    final repo = _GatedRepo();
    final gate = Completer<void>();
    repo.gates.add(gate); // the very first build() read hangs at spent == 0
    final container = ProviderContainer(
      overrides: [
        financeRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
    );
    addTearDown(container.dispose);
    container.listen(financeControllerProvider, (_, _) {});
    container.listen(expenseHistoryProvider, (_, _) {});
    await _settle();

    repo.spent = 12.5; // booked while the first load is still running
    final controller = container.read(financeControllerProvider.notifier);
    final activation = controller.refreshOnActivation();
    gate.complete();
    await activation;
    await _settle();

    expect(container.read(financeControllerProvider).value!.status.spent, 12.5);
  });

  test('repeated overlapping refreshes end on the latest server state', () async {
    final repo = _GatedRepo();
    final container = ProviderContainer(
      overrides: [
        financeRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
    );
    addTearDown(container.dispose);
    container.listen(financeControllerProvider, (_, _) {});
    container.listen(expenseHistoryProvider, (_, _) {});
    await _settle();
    final controller = container.read(financeControllerProvider.notifier);
    final baseline = repo.statusFetches;

    final g1 = Completer<void>();
    repo.gates.add(g1);
    final first = controller.refresh();
    await _settle();
    repo.spent = 5;
    final second = controller.refresh();
    repo.spent = 9.75;
    final third = controller.refresh();
    g1.complete();
    await Future.wait([first, second, third]);
    await _settle();

    expect(container.read(financeControllerProvider).value!.status.spent, 9.75);
    expect(
      repo.statusFetches - baseline,
      lessThanOrEqualTo(2),
      reason: 'overlapping requests coalesce into one follow-up, no storm',
    );
    expect(container.read(financeControllerProvider).isLoading, isFalse);
  });
}

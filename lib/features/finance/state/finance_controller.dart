import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../../app/navigation.dart';
import '../../auth/state/session_controller.dart';
import '../data/finance_repository.dart';
import '../models/finance_models.dart';

final _idempotencyRandom = Random();

/// A fresh key per logical submit action — unique enough to scope one
/// user tap (not cryptographic; the backend's real safety net is its
/// unique constraint on `(workspace, user, key)`, this just needs to not
/// collide between two different taps).
String _newIdempotencyKey() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_idempotencyRandom.nextInt(1 << 32)}';

/// Loads the full finance overview (status + efficiency chart + WG ledger)
/// in parallel and owns the "Als bezahlt markieren" ledger mutation.
///
/// This controller deliberately keeps [FinanceOverview.ledgerStatus] as the
/// FULL, unfiltered workspace ledger — it is not this controller's job to
/// decide what's "relevant to me"; that's `FinanceOverview.myOpenSettlements`,
/// a pure derived getter recomputed from the current state on every read
/// (including right after the optimistic update below), so it can never go
/// stale independently of `ledgerStatus`.
class FinanceController extends AutoDisposeAsyncNotifier<FinanceOverview> {
  @override
  Future<FinanceOverview> build() async {
    final repo = ref.watch(financeRepositoryProvider);
    final workspaceId = ref.watch(activeWorkspaceIdProvider);
    final results = await Future.wait<dynamic>([
      repo.fetchStatus(workspaceId),
      repo.fetchEfficiency(workspaceId),
      repo.fetchLedger(workspaceId),
    ]);
    return FinanceOverview(
      status: results[0] as FinanceStatus,
      efficiency: results[1] as Efficiency,
      ledgerStatus: results[2] as LedgerStatus,
    );
  }

  Future<void>? _running;
  bool _again = false;

  /// Reloads the overview. Overlapping calls are coalesced: while a load is in
  /// flight, further calls only mark "one more load needed" and share the
  /// running future. The loop ends on the first load that no newer request
  /// followed, so the last state shown always comes from a load that started
  /// after the latest request (no lost update, no unbounded loop).
  Future<void> refresh() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _refreshLoop().whenComplete(() => _running = null);
  }

  Future<void> _refreshLoop() async {
    do {
      _again = false;
      final previous = state.valueOrNull;
      state = const AsyncLoading<FinanceOverview>().copyWithPrevious(state);
      final next = await AsyncValue.guard(build);
      // A failed refresh never erases data the user can already see: the error
      // is recorded but the last good overview stays the value.
      state =
          next.hasError && previous != null
              ? AsyncError<FinanceOverview>(
                next.error!,
                next.stackTrace ?? StackTrace.empty,
              ).copyWithPrevious(AsyncData(previous))
              : next;
      // The expense history is part of the same Finance state: whatever
      // refreshed the overview (a new expense, a settlement, a consumption)
      // must not leave a stale history list behind.
      ref.invalidate(expenseHistoryProvider);
    } while (_again);
  }

  /// Refreshes once when the Finance world becomes the active page again.
  ///
  /// The five worlds live in a kept-alive `PageView`, so returning to Finance
  /// does not rebuild this controller; without this, data changed elsewhere
  /// (another device, another member) stays stale until a pull-to-refresh.
  /// Unlike [refresh], a failure here never replaces a usable screen with an
  /// error card: the previous data stays visible and pull-to-refresh / the
  /// retry affordance remain available.
  Future<void> refreshOnActivation() async {
    final previous = state.valueOrNull;
    if (state.isLoading && _running == null) {
      // The initial load is in flight. It may have read BEFORE the change that
      // asked for this refresh (a just-booked purchase): wait for it, then
      // load once more instead of dropping the request.
      try {
        await future;
      } catch (_) {}
    }
    await refresh();
    if (previous != null && state.hasError) {
      state = AsyncData(previous);
    }
  }

  /// "Ausgabe löschen" — removes one expense and reverses exactly its own
  /// ledger effect (backend-canonical). Afterwards EVERYTHING it touched is
  /// refreshed: history, spent/remaining budget, balances and open
  /// settlements (via [syncAllDomains]). Even on failure the refresh runs,
  /// so a 404 (already deleted) or 403 never leaves a ghost row behind.
  Future<void> deleteExpense(Expense expense) async {
    try {
      await ref
          .read(financeRepositoryProvider)
          .deleteExpense(ref.read(activeWorkspaceIdProvider), expense.id);
    } finally {
      await syncAllDomains(ref);
    }
  }

  /// "✓ Als bezahlt markieren" — books a real settlement transaction.
  ///
  /// The optimistic flip stays (the row greys out immediately), but it is no
  /// longer the only thing that happens: `POST /ledger/{ws}/settle` records
  /// the payment and rebalances both members. On failure (including the
  /// backend's participant-level 403, or a 422 for a malformed/stale
  /// request) the change is rolled back by the refresh in `finally` and the
  /// error propagates to the caller's snackbar.
  ///
  /// `entry` here only ever comes from `WgLedgerCard`, which only ever
  /// renders entries from `overview.myOpenSettlements` — so by the time
  /// this is called, `entry` is already known to involve the current
  /// member. This method still updates the full `ledgerStatus.entries`
  /// list (not a filtered copy), because `myOpenSettlements` is a derived
  /// getter that recomputes correctly regardless.
  Future<void> settle(LedgerEntry entry) async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(
        previous.copyWith(
          ledgerStatus: LedgerStatus(
            currentMemberId: previous.ledgerStatus.currentMemberId,
            entries: [
              for (final e in previous.ledger)
                e.id == entry.id ? e.copyWith(settled: true) : e,
            ],
          ),
        ),
      );
    }
    try {
      await ref
          .read(financeRepositoryProvider)
          .settle(ref.read(activeWorkspaceIdProvider), entry);
    } finally {
      // A settlement moves money between members, which the household screen
      // shows as per-member balances — so this is a cross-domain refresh.
      await syncAllDomains(ref);
    }
  }

  /// Records a new expense (SPEC-014B) — a personal entry when [split] is
  /// null, a real shared obligation otherwise. The backend is the only
  /// thing that resolves/validates the split and mutates balances; this
  /// method just submits the caller's intent and refreshes state.
  ///
  /// Unlike [settle], there's no meaningful optimistic update here (the
  /// resulting split/balances are backend-computed, not something this
  /// screen can predict) — the whole overview simply reloads afterward via
  /// [syncAllDomains], same as every other mutating action in the app.
  Future<Expense> createExpense({
    required double amount,
    required String description,
    String? category,
    DateTime? occurredAt,
    String? payerMemberId,
    ExpenseSplitInput? split,
  }) async {
    try {
      return await ref
          .read(financeRepositoryProvider)
          .createExpense(
            ref.read(activeWorkspaceIdProvider),
            amount: amount,
            description: description,
            category: category,
            occurredAt: occurredAt,
            payerMemberId: payerMemberId,
            split: split,
            idempotencyKey: _newIdempotencyKey(),
          );
    } finally {
      await syncAllDomains(ref);
    }
  }
}

final financeControllerProvider =
    AsyncNotifierProvider.autoDispose<FinanceController, FinanceOverview>(
      FinanceController.new,
    );

/// The current month's food expenses (newest first). Invalidated by
/// [FinanceController.refresh], so every cross-domain sync refreshes it too.
final expenseHistoryProvider = FutureProvider.autoDispose<List<Expense>>((
  ref,
) async {
  return ref
      .watch(financeRepositoryProvider)
      .fetchExpenses(ref.watch(activeWorkspaceIdProvider));
});

/// Refreshes Finance exactly once each time the Finance world becomes the
/// active page (bottom-nav tap, swipe that settles, or a programmatic jump —
/// all of them write [selectedTabProvider]). It fires on a tab CHANGE only, so
/// ordinary rebuilds, or staying on Finance, never refetch.
///
/// When the controller does not exist yet (the page is built lazily on first
/// visit) its own first build performs the initial load, so nothing is
/// refreshed here — that would fetch twice.
final financeActivationRefreshProvider = Provider<void>((ref) {
  ref.listen<SavvyTab>(selectedTabProvider, (previous, next) {
    if (next != SavvyTab.finance || previous == SavvyTab.finance) return;
    if (!ref.exists(financeControllerProvider)) return;
    unawaited(
      ref.read(financeControllerProvider.notifier).refreshOnActivation(),
    );
  });
});

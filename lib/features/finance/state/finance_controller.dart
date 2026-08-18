import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../auth/state/session_controller.dart';
import '../data/finance_repository.dart';
import '../models/finance_models.dart';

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
    final results = await Future.wait<dynamic>([
      repo.fetchStatus(ref.read(activeWorkspaceIdProvider)),
      repo.fetchEfficiency(ref.read(activeWorkspaceIdProvider)),
      repo.fetchLedger(ref.read(activeWorkspaceIdProvider)),
    ]);
    return FinanceOverview(
      status: results[0] as FinanceStatus,
      efficiency: results[1] as Efficiency,
      ledgerStatus: results[2] as LedgerStatus,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading<FinanceOverview>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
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
}

final financeControllerProvider =
    AsyncNotifierProvider.autoDispose<FinanceController, FinanceOverview>(
        FinanceController.new);

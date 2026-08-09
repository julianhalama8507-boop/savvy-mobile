import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../auth/state/session_controller.dart';
import '../data/finance_repository.dart';
import '../models/finance_models.dart';

/// Loads the full finance overview (status + efficiency chart + WG ledger)
/// in parallel and owns the "Als bezahlt markieren" ledger mutation.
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
  /// the payment and rebalances both members. On failure the change is
  /// rolled back by the refresh in `finally` and the error propagates to the
  /// caller's snackbar.
  Future<void> settle(LedgerEntry entry) async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(
        previous.copyWith(
          ledgerStatus: LedgerStatus(
            currentRoommateId: previous.ledgerStatus.currentRoommateId,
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

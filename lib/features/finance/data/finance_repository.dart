import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/finance_models.dart';

/// Repository for the Finance domain.
///
/// Endpoints (`savvy/api/v1/routers/finance.py`, `routers/ledger.py`):
///  * `GET  /finance/{workspace_id}/status`
///  * `GET  /finance/{workspace_id}/efficiency-chart`
///  * `GET  /ledger/{workspace_id}`            (balances + settlements)
///  * `POST /ledger/{workspace_id}/settle`     `{from, to, amount}`
///
/// SPEC-005 fix: the WG ledger used to be requested from
/// `/finance/{ws}/ledger` and settled via `/finance/{ws}/ledger/{id}/settle`.
/// Neither route has ever existed. Both calls caught the 404 and treated it
/// as "Household Tier not shipped yet", so the card stayed empty forever and
/// settling was purely cosmetic. The real ledger router was additionally
/// mounted at `/api/v1/ledger/ledger/{ws}` because of a double prefix in
/// `main.py` — fixed there. The 404 fallbacks are gone: a missing endpoint
/// must be loud.
class FinanceRepository {
  const FinanceRepository(this._client);

  final ApiClient _client;

  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    final json = await _client.getObject('/finance/$workspaceId/status');
    return FinanceStatus.fromJson(json);
  }

  Future<Efficiency> fetchEfficiency(String workspaceId) async {
    final json =
        await _client.getObject('/finance/$workspaceId/efficiency-chart');
    return Efficiency.fromJson(json);
  }

  /// Fetches balances and the derived "who pays whom" settlements.
  Future<LedgerStatus> fetchLedger(String workspaceId) async {
    final json = await _client.getObject('/ledger/$workspaceId');
    return LedgerStatus.fromJson(json);
  }

  /// Books a settlement payment between two roommates.
  ///
  /// Returns the refreshed ledger, so the caller does not need a second GET.
  Future<LedgerStatus> settle(String workspaceId, LedgerEntry entry) async {
    final json = await _client.postObject(
      '/ledger/$workspaceId/settle',
      body: {
        'from_roommate_id': entry.fromRoommateId,
        'to_roommate_id': entry.toRoommateId,
        'amount': entry.amount,
      },
    );
    return LedgerStatus.fromJson(json);
  }

  /// Persists the workspace's canonical monthly food budget
  /// (`Workspace.monthly_budget` — see `savvy/domain/finance/router.py`).
  ///
  /// This is the budget onboarding completion checks for. Previously the
  /// onboarding setup step only ever held this value in local draft state
  /// and bundled it into a payload the completion endpoint ignores — this
  /// is the real, dedicated persistence call.
  Future<void> updateBudget(String workspaceId, double monthlyBudget) async {
    await _client.patchObject(
      '/finance/$workspaceId/budget',
      body: {'monthly_budget': monthlyBudget},
    );
  }
}

final financeRepositoryProvider = Provider<FinanceRepository>(
  (ref) => FinanceRepository(ref.watch(apiClientProvider)),
);

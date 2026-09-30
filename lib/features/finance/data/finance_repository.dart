import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/finance_models.dart';

/// Repository for the Finance domain.
///
/// Endpoints (current, active backend — `savvy/domain/finance/router.py`,
/// `savvy/domain/ledger_router.py`):
///  * `GET  /finance/{workspace_id}/status`
///  * `GET  /finance/{workspace_id}/efficiency-chart`
///  * `GET  /ledger/{workspace_id}`            (balances + settlements)
///  * `POST /ledger/{workspace_id}/settle`     `{from_member_id, to_member_id}`
///
/// SPEC-011D fix: neither `efficiency-chart` nor `/ledger/{ws}` existed in
/// the active FastAPI app — this repository's contract had drifted onto a
/// legacy `/api/v1` design that was never mounted by the served
/// application (`savvy.main:app`). Both routes now exist in the current
/// architecture; the 404s are gone.
///
/// `settle` sends no `amount`. The backend derives the exact amount to
/// settle from the currently open obligation itself (see
/// `savvy/domain/ledger_router.py`'s "Settlement integrity" section) — the
/// client only identifies *which* pair to settle. The backend's request
/// schema also rejects any unknown field outright (`extra="forbid"`), so
/// this repository must never add fields beyond
/// `from_member_id`/`to_member_id` here without a matching backend change.
///
/// Note: `fetchLedger` returns the FULL workspace-wide ledger (may include
/// settlements between two other members) — filtering that down to what's
/// relevant to the current user for the personal Finance card is done in
/// `FinanceOverview.myOpenSettlements`, not here; this repository stays a
/// faithful mirror of the backend response.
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

  /// Fetches balances and the derived "who pays whom" settlements for the
  /// WHOLE workspace.
  Future<LedgerStatus> fetchLedger(String workspaceId) async {
    final json = await _client.getObject('/ledger/$workspaceId');
    return LedgerStatus.fromJson(json);
  }

  /// Books a settlement payment between two household members. The amount
  /// is never sent — the backend derives and applies exactly the real,
  /// currently-open amount for this (from, to) pair, so this call can
  /// neither over-settle nor settle a pair with no open obligation. The
  /// backend also enforces that the caller must be one of the two named
  /// participants (debtor or creditor) — an unrelated workspace member's
  /// call is rejected with 403 server-side, regardless of what the UI
  /// happens to show.
  ///
  /// Returns the refreshed ledger, so the caller does not need a second GET.
  Future<LedgerStatus> settle(String workspaceId, LedgerEntry entry) async {
    final json = await _client.postObject(
      '/ledger/$workspaceId/settle',
      body: {
        'from_member_id': entry.fromMemberId,
        'to_member_id': entry.toMemberId,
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

  /// The workspace's food expenses for one month (`GET
  /// /finance/{ws}/expenses`, current month by default), newest first,
  /// each with its resolved split. Every active member sees the shared list.
  Future<List<Expense>> fetchExpenses(String workspaceId) async {
    final json = await _client.getList('/finance/$workspaceId/expenses');
    return json
        .map((e) => Expense.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Deletes one expense and lets the backend reverse exactly its own
  /// ledger effect (`DELETE /finance/{ws}/expenses/{id}`, creator only —
  /// 403 for anyone else, 404 if it is already gone). This is the only
  /// correction mechanism: settlements, consumption obligations, purchases
  /// and price observations are immutable history and are never deleted.
  Future<void> deleteExpense(String workspaceId, String expenseId) =>
      _client.delete('/finance/$workspaceId/expenses/$expenseId');

  /// Records a food expense (SPEC-014B). `payerMemberId` omitted defaults
  /// server-side to the caller's own membership; `split` omitted keeps this
  /// a personal expense (counts toward spending, creates no ledger debt) —
  /// this repository never invents a split the caller didn't ask for.
  ///
  /// [idempotencyKey], if supplied, is sent as the `Idempotency-Key` header
  /// so a retried submit (double-tap, a timed-out-but-actually-succeeded
  /// request) returns the original expense instead of creating a second one
  /// — see `savvy/domain/finance/models.py::ExpenseIdempotencyKey`.
  Future<Expense> createExpense(
    String workspaceId, {
    required double amount,
    required String description,
    String? category,
    DateTime? occurredAt,
    String? payerMemberId,
    ExpenseSplitInput? split,
    String? idempotencyKey,
  }) async {
    final json = await _client.postObject(
      '/finance/$workspaceId/expenses',
      body: {
        'amount': amount,
        'description': description,
        if (category != null) 'category': category,
        if (occurredAt != null)
          'occurred_at': occurredAt.toIso8601String().split('T').first,
        if (payerMemberId != null) 'payer_member_id': payerMemberId,
        if (split != null) 'split': split.toRequestJson(),
      },
      headers: idempotencyKey == null
          ? null
          : {'Idempotency-Key': idempotencyKey},
    );
    return Expense.fromJson(json);
  }
}

final financeRepositoryProvider = Provider<FinanceRepository>(
  (ref) => FinanceRepository(ref.watch(apiClientProvider)),
);

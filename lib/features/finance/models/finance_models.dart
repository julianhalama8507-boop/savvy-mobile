/// Dart models mirroring the backend Pydantic schemas `FinanceStatusOut`
/// and `EfficiencyOut`, plus the WG ledger (`LedgerStatusOut`) and the
/// combined [FinanceOverview] view state.
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();

/// P1-D correction: the current, live `FinanceStatusOut`
/// (`savvy/domain/finance/schemas.py`) has exactly four fields — the old
/// "Asset vs. Consumption" engine (`asset_purchases_month`,
/// `inventory_asset_value`) was retired in SPEC-011D in favor of the real
/// `FoodExpense` ledger, but this model kept reading those two retired
/// fields through a tolerant helper that silently turned "the backend does
/// not have this concept" into "the backend says €0" — a fabricated value,
/// not a fact (Savvy's UNKNOWN > INVENTED VALUE rule). Both fields, and
/// every UI that rendered them, are removed as of this correction; the
/// current inventory value is available only as a live snapshot computed
/// from actually-loaded `InventoryItem`s (see
/// `features/today/widgets/budget_inventory_chart.dart`), never as a
/// backend-reported aggregate.
///
/// All four remaining fields are declared required and non-null by the
/// backend's own `FinanceStatusOut` — [_requiredDouble] fails loudly
/// (`FormatException`) rather than silently substituting `0.0` for a
/// missing/null/malformed value, so a real contract regression surfaces as
/// a crash during development, not as a quietly wrong "€0" in production.
/// This is deliberately a `FinanceStatus`-local helper, not a change to the
/// shared tolerant `_asDouble` above, which other models in this file still
/// legitimately rely on for fields the backend does document as optional.
double _requiredDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) return value.toDouble();
  throw FormatException(
    'FinanceStatus: "$key" is required by the current backend contract '
    '(FinanceStatusOut) and must be a number — got '
    '${value == null ? 'null/missing' : value.runtimeType}.',
  );
}

/// Mirrors `FinanceStatusOut`.
class FinanceStatus {
  const FinanceStatus({
    required this.budget,
    required this.spent,
    required this.remaining,
    required this.dailyAllowance,
  });

  final double budget;

  /// Monthly expense total, summed server-side from recorded `FoodExpense`
  /// ledger rows for the current calendar month
  /// (`savvy/domain/finance/service.py::spent_this_month`) — nothing else.
  /// This is deliberately NOT inventory consumption, discarded/wasted
  /// inventory, or a Shopping/barcode purchase: none of those currently
  /// create a `FoodExpense` row on the backend, so none of them affect
  /// this figure. A real food expense only ever enters here via the
  /// explicit "Ausgabe erfassen" flow (`FinanceRepository.createExpense`).
  final double spent;
  final double remaining;
  final double dailyAllowance;

  /// 0..1 fraction of the budget already spent.
  double get spentFraction =>
      budget <= 0 ? 0 : (spent / budget).clamp(0.0, 1.0).toDouble();

  factory FinanceStatus.fromJson(Map<String, dynamic> json) => FinanceStatus(
    budget: _requiredDouble(json, 'budget'),
    spent: _requiredDouble(json, 'spent'),
    remaining: _requiredDouble(json, 'remaining'),
    dailyAllowance: _requiredDouble(json, 'daily_allowance'),
  );

  Map<String, dynamic> toJson() => {
    'budget': budget,
    'spent': spent,
    'remaining': remaining,
    'daily_allowance': dailyAllowance,
  };
}

/// One day of the budget-relevant spending series
/// (`EfficiencyOut.spending_last_7_days`: `{date, total}`).
class SpendingDay {
  const SpendingDay({required this.date, required this.total});

  final DateTime date;
  final double total;

  factory SpendingDay.fromJson(Map<String, dynamic> json) => SpendingDay(
    date: DateTime.parse(json['date'] as String),
    total: _asDouble(json['total']),
  );

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String().split('T').first,
    'total': total,
  };
}

/// Mirrors `EfficiencyOut` — consumed vs. wasted value + 7-day series.
///
/// **SPEC-011D CTO correction.** The backend has no waste-tracking domain
/// at all (see the Pydantic `EfficiencyOut` docstring) — `wastedEur` is
/// always `0` and `efficiencyPct` is therefore always a derived `1.0`,
/// which is NOT a real measured "100% efficient" score, just an artifact
/// of dividing by a number that's always zero. [wasteTrackingAvailable]
/// is the new, honest signal: UI code must check it before presenting
/// [efficiencyPct] as a real metric — see `WasteEfficiencyMeter`, which
/// now shows a neutral "not tracked" state instead of a colored ring when
/// this is `false`.
class Efficiency {
  const Efficiency({
    required this.consumedEur,
    required this.wastedEur,
    required this.efficiencyPct,
    required this.wasteTrackingAvailable,
    required this.spendingLast7Days,
  });

  final double consumedEur;
  final double wastedEur;

  /// 0..1 fraction (backend rounds to 4 decimals). Only meaningful when
  /// [wasteTrackingAvailable] is `true` — see class doc.
  final double efficiencyPct;

  /// `false` today (no waste-tracking domain exists in the backend). UI
  /// must not present [efficiencyPct] as a real measured percentage while
  /// this is `false`.
  final bool wasteTrackingAvailable;

  final List<SpendingDay> spendingLast7Days;

  factory Efficiency.fromJson(Map<String, dynamic> json) => Efficiency(
    consumedEur: _asDouble(json['consumed_eur']),
    wastedEur: _asDouble(json['wasted_eur']),
    efficiencyPct: _asDouble(json['efficiency_pct']),
    // Older/mismatched backends that don't send this new additive
    // field default to `false` — the safe, truthful default (never
    // presented as a real metric) rather than assuming `true`.
    wasteTrackingAvailable: json['waste_tracking_available'] as bool? ?? false,
    spendingLast7Days:
        (json['spending_last_7_days'] as List<dynamic>? ?? const [])
            .map((d) => SpendingDay.fromJson(d as Map<String, dynamic>))
            .toList(),
  );

  Map<String, dynamic> toJson() => {
    'consumed_eur': consumedEur,
    'wasted_eur': wastedEur,
    'efficiency_pct': efficiencyPct,
    'waste_tracking_available': wasteTrackingAvailable,
    'spending_last_7_days': spendingLast7Days.map((d) => d.toJson()).toList(),
  };
}

/// One open balance of the WG shared ledger.
///
/// **SPEC-011D correction.** This used to mirror a hypothetical legacy
/// `Roommate`/`LedgerTransaction` backend with integer roommate ids. That
/// domain was never part of the current Alembic-managed schema (it lived
/// in a since-abandoned, pre-Stage-1 model module) — the actually-active
/// backend represents household members as `WorkspaceMember` rows with
/// **UUID string ids** (the same ids `HouseholdMemberOut.id` already
/// uses). `fromMemberId`/`toMemberId` are typed `String` to match.
///
/// The data lives at `GET /ledger/{ws}`, which returns the FULL
/// workspace-wide balances plus a derived `settlements` array ("who pays
/// whom how much" — see `savvy/domain/ledger_router.py::_compute_settlements`).
/// Each settlement maps to one [LedgerEntry].
///
/// **Identity correction:** identity is carried on this class as
/// [fromMemberId]/[toMemberId] — real, stable UUIDs — specifically so UI
/// code (`WgLedgerCard`) can determine "is this me?" by comparing IDs
/// against `LedgerStatus.currentMemberId`, never by matching [debtor]/
/// [creditor] display-name text against the literal word "du". The
/// backend returns real display names in those two fields, never the
/// literal string "du" — comparing against it was always false.
///
/// **Participant-filtering correction.** The workspace-wide ledger
/// response may legitimately contain settlements that involve neither
/// party being the current user (e.g. "Alex owes Mia" while Julian is
/// logged in) — that's valid backend behavior (a household owner may need
/// the whole picture). [debtorIsMe]/[creditorIsMe] are provided so callers
/// can determine relevance explicitly; see
/// `FinanceOverview.myOpenSettlements`, which is the single place that
/// decides which entries belong on the *personal* Finance card — never
/// infer "is this mine?" from a binary `!debtorIsMe` check, since that
/// silently misclassifies a third-party entry as "owed to me".
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.debtor,
    required this.creditor,
    required this.amount,
    required this.memo,
    required this.settled,
    required this.fromMemberId,
    required this.toMemberId,
  });

  /// Synthetic, stable within one response — settlements are derived, not
  /// stored, so there is no server-side row id to use.
  final String id;

  /// Who owes — a real display name, never the literal string "du".
  final String debtor;

  /// Who gets paid — a real display name, never the literal string "du".
  final String creditor;

  final double amount;
  final String memo;
  final bool settled;

  /// Member ids (UUID strings) — what `POST /ledger/{ws}/settle` actually
  /// books against, and what identity checks must compare, never display
  /// names.
  final String fromMemberId;
  final String toMemberId;

  /// True if the current user is the one who owes on this entry. Compares
  /// IDs, never display text.
  bool debtorIsMe(String currentMemberId) => fromMemberId == currentMemberId;

  /// True if the current user is the one owed on this entry.
  bool creditorIsMe(String currentMemberId) => toMemberId == currentMemberId;

  /// True only when the current user is a participant of this entry at
  /// all (either side) — i.e. this entry belongs on the personal Finance
  /// card. An entry between two OTHER members is not relevant, even
  /// though it may legitimately appear in the workspace-wide ledger
  /// response.
  bool isRelevantTo(String currentMemberId) =>
      debtorIsMe(currentMemberId) || creditorIsMe(currentMemberId);

  LedgerEntry copyWith({bool? settled}) => LedgerEntry(
    id: id,
    debtor: debtor,
    creditor: creditor,
    amount: amount,
    memo: memo,
    settled: settled ?? this.settled,
    fromMemberId: fromMemberId,
    toMemberId: toMemberId,
  );

  /// Builds an entry from one element of `LedgerStatusOut.settlements`.
  factory LedgerEntry.fromSettlement(Map<String, dynamic> json) {
    final from = json['from_member_id'] as String? ?? '';
    final to = json['to_member_id'] as String? ?? '';
    final debtor = json['from_name'] as String? ?? '';
    final creditor = json['to_name'] as String? ?? '';
    return LedgerEntry(
      // Deterministic id from the pair, so a rebuild does not reshuffle
      // widget keys while the list is on screen.
      id: '$from:$to',
      debtor: debtor,
      creditor: creditor,
      amount: _asDouble(json['amount']),
      memo: 'Ausgleich $debtor → $creditor',
      // `settlements` only ever contains open balances — a settled one
      // disappears from the next response instead of turning into a
      // greyed-out row.
      settled: false,
      fromMemberId: from,
      toMemberId: to,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'debtor': debtor,
    'creditor': creditor,
    'amount': amount,
    'memo': memo,
    'settled': settled,
    'from_member_id': fromMemberId,
    'to_member_id': toMemberId,
  };
}

/// Mirrors `LedgerStatusOut` — per-member balances plus derived settlements
/// for the WHOLE workspace (may include entries not involving the current
/// user — see [LedgerEntry] doc).
class LedgerStatus {
  const LedgerStatus({required this.currentMemberId, required this.entries});

  /// The member row representing the acting user (a real UUID string) —
  /// the one and only correct way to tell "du schuldest" from "du
  /// bekommst". Never derive identity from display-name text.
  final String currentMemberId;

  final List<LedgerEntry> entries;

  factory LedgerStatus.fromJson(Map<String, dynamic> json) => LedgerStatus(
    currentMemberId: json['current_member_id'] as String? ?? '',
    entries:
        (json['settlements'] as List<dynamic>? ?? const [])
            .map((s) => LedgerEntry.fromSettlement(s as Map<String, dynamic>))
            .toList(),
  );
}

/// Net personal balance across a set of ledger entries, from the
/// perspective of [currentMemberId]: positive when others owe the current
/// member more than the current member owes others, negative the other
/// way. An entry that involves neither the current member as debtor nor
/// as creditor contributes exactly `0` — this is the single, tested
/// definition of "personal net balance" shared by [FinanceOverview] and
/// `WgLedgerCard`, so both agree by construction rather than by two
/// independently-written loops.
double netBalanceFor(String currentMemberId, List<LedgerEntry> entries) {
  var net = 0.0;
  for (final entry in entries) {
    if (entry.creditorIsMe(currentMemberId)) net += entry.amount;
    if (entry.debtorIsMe(currentMemberId)) net -= entry.amount;
  }
  return net;
}

/// One participant's resolved share of a shared expense. Mirrors
/// `ExpenseSplitShareOut` (SPEC-014B).
class ExpenseSplitShare {
  const ExpenseSplitShare({required this.memberId, required this.amount});

  final String memberId;
  final double amount;

  factory ExpenseSplitShare.fromJson(Map<String, dynamic> json) =>
      ExpenseSplitShare(
        memberId: json['member_id'] as String? ?? '',
        amount: _asDouble(json['amount']),
      );
}

/// The resolved split of a shared expense, as the backend computed/
/// validated it. Mirrors `ExpenseSplitOut`. `null` on the parent [Expense]
/// means a personal expense — no shared debt, never a fabricated 50/50.
class ExpenseSplit {
  const ExpenseSplit({required this.mode, required this.shares});

  final String mode;
  final List<ExpenseSplitShare> shares;

  factory ExpenseSplit.fromJson(Map<String, dynamic> json) => ExpenseSplit(
    mode: json['mode'] as String? ?? '',
    shares:
        (json['shares'] as List<dynamic>? ?? const [])
            .map((s) => ExpenseSplitShare.fromJson(s as Map<String, dynamic>))
            .toList(),
  );
}

/// What the user has explicitly decided about a shared expense's split —
/// pure client-side *intent*, sent to the backend for it to validate and
/// resolve into real per-member shares. Never used to compute or persist
/// an authoritative balance on this side (see SPEC-014B's "no
/// client-computed ledger" rule) — [toRequestJson] is the only thing this
/// type is for.
sealed class ExpenseSplitInput {
  const ExpenseSplitInput();

  Map<String, dynamic> toRequestJson();
}

/// Equal split: the user only picks who's in — the backend divides the
/// amount deterministically (see `savvy/domain/finance/money.py`).
class EqualSplitInput extends ExpenseSplitInput {
  const EqualSplitInput(this.participantMemberIds);

  final List<String> participantMemberIds;

  @override
  Map<String, dynamic> toRequestJson() => {
    'mode': 'equal',
    'participant_member_ids': participantMemberIds,
  };
}

/// Exact split: the user supplies every participant's amount themselves.
/// The backend still re-validates the sum equals the total exactly (422
/// otherwise) — this is a UX convenience, never trusted as authoritative.
class ExactSplitInput extends ExpenseSplitInput {
  const ExactSplitInput(this.shares);

  /// memberId -> amount, in participant-selection order.
  final Map<String, double> shares;

  @override
  Map<String, dynamic> toRequestJson() => {
    'mode': 'exact',
    'shares': [
      for (final entry in shares.entries)
        {'member_id': entry.key, 'amount': entry.value},
    ],
  };
}

/// Mirrors `ExpenseOut` (SPEC-014B) — one recorded food expense, with its
/// resolved payer and split (`split == null` for a personal/no-debt entry).
class Expense {
  const Expense({
    required this.id,
    required this.workspaceId,
    required this.payerMemberId,
    required this.amount,
    required this.occurredAt,
    required this.description,
    required this.category,
    required this.split,
    this.ownerId,
  });

  final String id;
  final String workspaceId;

  /// `User.id` of whoever recorded the expense. The backend only lets this
  /// user delete it (403 otherwise) — the UI uses it to hide the action for
  /// everyone else, but the backend stays authoritative.
  final int? ownerId;

  /// `WorkspaceMember.id` of whoever actually paid. Null only for rows
  /// created before SPEC-014B that the backend never fabricated a payer
  /// for — every new expense always has one.
  final String? payerMemberId;

  final double amount;
  final DateTime occurredAt;
  final String description;
  final String? category;
  final ExpenseSplit? split;

  factory Expense.fromJson(Map<String, dynamic> json) => Expense(
    id: json['id'] as String? ?? '',
    workspaceId: json['workspace_id'] as String? ?? '',
    ownerId: (json['owner_id'] as num?)?.toInt(),
    payerMemberId: json['payer_member_id'] as String?,
    amount: _asDouble(json['amount']),
    occurredAt: DateTime.parse(json['occurred_at'] as String),
    description: json['description'] as String? ?? '',
    category: json['category'] as String?,
    split:
        json['split'] == null
            ? null
            : ExpenseSplit.fromJson(json['split'] as Map<String, dynamic>),
  );
}

/// Combined view state for the Finance screen (SPEC-003, Deliverable 3).
class FinanceOverview {
  const FinanceOverview({
    required this.status,
    required this.efficiency,
    required this.ledgerStatus,
  });

  final FinanceStatus status;
  final Efficiency efficiency;
  final LedgerStatus ledgerStatus;

  /// The full workspace-wide open ledger — may contain settlements between
  /// two OTHER members. Kept available (not destroyed) for any future
  /// household-wide ledger view; the personal Finance card must use
  /// [myOpenSettlements] instead, never this directly.
  List<LedgerEntry> get ledger => ledgerStatus.entries;

  List<LedgerEntry> get openLedger =>
      ledger.where((e) => !e.settled).toList(growable: false);

  /// Open settlements that actually involve the current member — the ONLY
  /// entries safe to render on the personal Finance card (row text, net
  /// balance, and the "Als bezahlt markieren" action all derive from this,
  /// never from [openLedger] directly). A settlement between two other
  /// members (e.g. "Alex owes Mia" while the current user is Julian) is a
  /// legitimate part of the workspace-wide ledger but must never be
  /// misrepresented as belonging to the current user.
  List<LedgerEntry> get myOpenSettlements => openLedger
      .where((e) => e.isRelevantTo(ledgerStatus.currentMemberId))
      .toList(growable: false);

  FinanceOverview copyWith({LedgerStatus? ledgerStatus}) => FinanceOverview(
    status: status,
    efficiency: efficiency,
    ledgerStatus: ledgerStatus ?? this.ledgerStatus,
  );
}

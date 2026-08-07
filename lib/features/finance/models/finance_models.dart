/// Dart models mirroring the backend Pydantic schemas `FinanceStatusOut`
/// and `EfficiencyOut`, plus the WG ledger (`LedgerStatusOut`) and the
/// combined [FinanceOverview] view state.
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// Mirrors `FinanceStatusOut`.
class FinanceStatus {
  const FinanceStatus({
    required this.budget,
    required this.spent,
    required this.remaining,
    required this.dailyAllowance,
    required this.assetPurchasesMonth,
    required this.inventoryAssetValue,
  });

  final double budget;

  /// Budget-relevant: consumed + wasted + cash.
  final double spent;
  final double remaining;
  final double dailyAllowance;
  final double assetPurchasesMonth;
  final double inventoryAssetValue;

  /// 0..1 fraction of the budget already spent.
  double get spentFraction =>
      budget <= 0 ? 0 : (spent / budget).clamp(0.0, 1.0).toDouble();

  factory FinanceStatus.fromJson(Map<String, dynamic> json) => FinanceStatus(
        budget: _asDouble(json['budget']),
        spent: _asDouble(json['spent']),
        remaining: _asDouble(json['remaining']),
        dailyAllowance: _asDouble(json['daily_allowance']),
        assetPurchasesMonth: _asDouble(json['asset_purchases_month']),
        inventoryAssetValue: _asDouble(json['inventory_asset_value']),
      );

  Map<String, dynamic> toJson() => {
        'budget': budget,
        'spent': spent,
        'remaining': remaining,
        'daily_allowance': dailyAllowance,
        'asset_purchases_month': assetPurchasesMonth,
        'inventory_asset_value': inventoryAssetValue,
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

  Map<String, dynamic> toJson() =>
      {'date': date.toIso8601String().split('T').first, 'total': total};
}

/// Mirrors `EfficiencyOut` — consumed vs. wasted value + 7-day series.
class Efficiency {
  const Efficiency({
    required this.consumedEur,
    required this.wastedEur,
    required this.efficiencyPct,
    required this.spendingLast7Days,
  });

  final double consumedEur;
  final double wastedEur;

  /// 0..1 fraction (backend rounds to 4 decimals).
  final double efficiencyPct;
  final List<SpendingDay> spendingLast7Days;

  /// Budget-relevant spend booked today (Verbrauchtes Tagesbudget).
  double get spentToday {
    final now = DateTime.now();
    for (final day in spendingLast7Days.reversed) {
      if (day.date.year == now.year &&
          day.date.month == now.month &&
          day.date.day == now.day) {
        return day.total;
      }
    }
    return spendingLast7Days.isEmpty ? 0 : spendingLast7Days.last.total;
  }

  factory Efficiency.fromJson(Map<String, dynamic> json) => Efficiency(
        consumedEur: _asDouble(json['consumed_eur']),
        wastedEur: _asDouble(json['wasted_eur']),
        efficiencyPct: _asDouble(json['efficiency_pct']),
        spendingLast7Days:
            (json['spending_last_7_days'] as List<dynamic>? ?? const [])
                .map((d) => SpendingDay.fromJson(d as Map<String, dynamic>))
                .toList(),
      );

  Map<String, dynamic> toJson() => {
        'consumed_eur': consumedEur,
        'wasted_eur': wastedEur,
        'efficiency_pct': efficiencyPct,
        'spending_last_7_days':
            spendingLast7Days.map((d) => d.toJson()).toList(),
      };
}

/// One open balance of the WG shared ledger.
///
/// **SPEC-005 correction.** This class used to describe a hypothetical
/// `GET /finance/{ws}/ledger` endpoint that was never implemented — the
/// repository swallowed the resulting 404 and returned an empty list, so
/// the WG card was permanently blank and "als bezahlt markieren" only ever
/// changed local state.
///
/// The real data lives at `GET /ledger/{ws}`, which returns per-member
/// balances plus a derived `settlements` array ("who pays whom how much" —
/// see `savvy/domain/ledger.compute_settlements`). Each settlement maps to
/// one [LedgerEntry]; the field names are kept so `WgLedgerCard` and the
/// Finance screen continue to work unchanged.
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.debtor,
    required this.creditor,
    required this.amount,
    required this.memo,
    required this.settled,
    required this.fromRoommateId,
    required this.toRoommateId,
  });

  /// Synthetic, stable within one response — settlements are derived, not
  /// stored, so there is no server-side row id to use.
  final int id;

  /// Who owes.
  final String debtor;

  /// Who gets paid.
  final String creditor;

  final double amount;
  final String memo;
  final bool settled;

  /// Roommate ids — what `POST /ledger/{ws}/settle` actually books against.
  final int fromRoommateId;
  final int toRoommateId;

  LedgerEntry copyWith({bool? settled}) => LedgerEntry(
        id: id,
        debtor: debtor,
        creditor: creditor,
        amount: amount,
        memo: memo,
        settled: settled ?? this.settled,
        fromRoommateId: fromRoommateId,
        toRoommateId: toRoommateId,
      );

  /// Builds an entry from one element of `LedgerStatusOut.settlements`.
  factory LedgerEntry.fromSettlement(Map<String, dynamic> json) {
    final from = _asInt(json['from_roommate_id']);
    final to = _asInt(json['to_roommate_id']);
    final debtor = json['from_name'] as String? ?? '';
    final creditor = json['to_name'] as String? ?? '';
    return LedgerEntry(
      // Deterministic id from the pair, so a rebuild does not reshuffle
      // widget keys while the list is on screen.
      id: from * 100000 + to,
      debtor: debtor,
      creditor: creditor,
      amount: _asDouble(json['amount']),
      memo: 'Ausgleich $debtor → $creditor',
      // `settlements` only ever contains open balances — a settled one
      // disappears from the next response instead of turning into a
      // greyed-out row.
      settled: false,
      fromRoommateId: from,
      toRoommateId: to,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'debtor': debtor,
        'creditor': creditor,
        'amount': amount,
        'memo': memo,
        'settled': settled,
        'from_roommate_id': fromRoommateId,
        'to_roommate_id': toRoommateId,
      };
}

/// Mirrors `LedgerStatusOut` — per-member balances plus derived settlements.
class LedgerStatus {
  const LedgerStatus({
    required this.currentRoommateId,
    required this.entries,
  });

  /// The roommate row representing the acting user, used to tell "du
  /// schuldest" from "du bekommst".
  final int currentRoommateId;

  final List<LedgerEntry> entries;

  factory LedgerStatus.fromJson(Map<String, dynamic> json) => LedgerStatus(
        currentRoommateId: _asInt(json['current_roommate_id']),
        entries: (json['settlements'] as List<dynamic>? ?? const [])
            .map((s) => LedgerEntry.fromSettlement(s as Map<String, dynamic>))
            .toList(),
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

  List<LedgerEntry> get ledger => ledgerStatus.entries;

  List<LedgerEntry> get openLedger =>
      ledger.where((e) => !e.settled).toList(growable: false);

  FinanceOverview copyWith({LedgerStatus? ledgerStatus}) => FinanceOverview(
        status: status,
        efficiency: efficiency,
        ledgerStatus: ledgerStatus ?? this.ledgerStatus,
      );
}

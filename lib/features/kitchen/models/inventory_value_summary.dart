import '../../../core/models/fact_knowledge.dart';
import 'inventory_models.dart';

/// The dominant reason a value summary is incomplete — used to choose the
/// right honest copy ("Preis unbekannt" vs. "nicht bestätigt"). When both
/// kinds of items are present, [unknown] wins: an explicit UNKNOWN is a
/// stronger signal than an unconfirmed LEGACY row (SPEC-022A.3).
enum InventoryValueKnowledge { complete, unknown, legacy }

/// A truth-aware aggregate of `InventoryItem.confirmedTotalValue` across a
/// list of items (SPEC-022A.3) — replaces the old blind sum of
/// `InventoryItem.totalValue`, which presented UNKNOWN/LEGACY compatibility
/// prices as if they were confirmed money.
///
/// [confirmedValue] only ever includes items whose price is actually
/// [FactKnowledge.known] — an UNKNOWN or LEGACY price is never guessed into
/// this figure. When [complete] is false the real total is only a lower
/// bound (some items' contribution is missing), so callers must render it
/// as "≥ X €", never a bare "X €".
class InventoryValueSummary {
  const InventoryValueSummary({
    required this.confirmedValue,
    required this.unknownItemCount,
    required this.legacyItemCount,
  });

  /// The exact sum of every item whose price is [FactKnowledge.known]. A
  /// genuinely empty or fully-known inventory makes this the real, exact
  /// total (see [complete]).
  final double confirmedValue;

  /// How many items have an explicitly UNKNOWN price.
  final int unknownItemCount;

  /// How many items have a LEGACY (unconfirmed, pre-truth-marker) price.
  final int legacyItemCount;

  /// True only when every item's price is known (including the trivial
  /// empty-inventory case) — [confirmedValue] is then the real, exact
  /// total, not merely a lower bound.
  bool get complete => unknownItemCount == 0 && legacyItemCount == 0;

  /// [InventoryValueKnowledge.unknown] takes precedence over
  /// [InventoryValueKnowledge.legacy] whenever both are present — an
  /// explicit "the backend knows this is unknown" is a stronger, more
  /// specific fact than an unconfirmed legacy row.
  InventoryValueKnowledge get knowledge {
    if (unknownItemCount > 0) return InventoryValueKnowledge.unknown;
    if (legacyItemCount > 0) return InventoryValueKnowledge.legacy;
    return InventoryValueKnowledge.complete;
  }

  factory InventoryValueSummary.fromItems(List<InventoryItem> items) {
    var confirmed = 0.0;
    var unknown = 0;
    var legacy = 0;
    for (final item in items) {
      final value = item.confirmedTotalValue;
      if (value != null) {
        confirmed += value;
      } else if (item.priceKnowledge == FactKnowledge.unknown) {
        unknown++;
      } else {
        legacy++;
      }
    }
    return InventoryValueSummary(
      confirmedValue: confirmed,
      unknownItemCount: unknown,
      legacyItemCount: legacy,
    );
  }
}

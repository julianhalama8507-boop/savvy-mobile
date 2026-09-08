import '../../../core/models/fact_knowledge.dart';
import '../models/inventory_models.dart';

/// SPEC-022A.3 — the one place an [InventoryItem]'s residual value is
/// turned into display text, shared by [InventoryTile] and
/// [InventoryGridCard] so both tiles honor the same truth rule: an
/// UNKNOWN or LEGACY price is never rendered as a confirmed "0,00 €" (or
/// any other number) — see [InventoryItem.confirmedTotalValue].
String inventoryValueLabel(InventoryItem item) {
  final value = item.confirmedTotalValue;
  if (value != null) return '${value.toStringAsFixed(2)} €';
  return item.priceKnowledge == FactKnowledge.unknown
      ? 'Preis unbekannt'
      : 'Preis nicht bestätigt';
}

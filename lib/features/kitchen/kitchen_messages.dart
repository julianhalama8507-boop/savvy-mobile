import '../../core/models/fact_knowledge.dart';
import 'models/inventory_models.dart';

/// SPEC-022A.3 — the exact snackbar copy for consume/discard, extracted as
/// pure functions so the truth rules ("never imply a Finance booking that
/// doesn't exist", "never present an unknown loss as a confirmed €0.00")
/// are directly unit-testable without pumping the whole Kitchen screen.

/// `POST /inventory/{ws}/{id}/consume` is a pure inventory-quantity
/// mutation — it does NOT debit any budget or write to any Finance table
/// (see `InventoryRepository.consume`'s doc comment). The old copy ("X €
/// als Verbrauch gebucht") implied a financial booking that never
/// happened; this states only what actually occurred.
String consumeMessage(String itemName) => '$itemName verzehrt · Bestand aktualisiert.';

/// `POST /inventory/{ws}/{id}/discard` does NOT write to any Finance
/// waste-history engine — no such canonical table exists in the active
/// backend schema (see `InventoryRepository.discard`'s doc comment). The
/// old copy ("im Waste-Engine der Finanzen gebucht") was factually wrong
/// and is removed entirely. The loss figure itself is shown only when
/// [DiscardResult.confirmedLossEur] is actually known — an UNKNOWN or
/// LEGACY price never renders as a confirmed "0,00 €" loss.
String discardMessage(String itemName, DiscardResult result) {
  if (!result.wasted) {
    return '$itemName entsorgt.';
  }
  final confirmed = result.confirmedLossEur;
  if (confirmed != null) {
    return '$itemName entsorgt · −${confirmed.toStringAsFixed(2)} € Warenwert.';
  }
  return result.lossKnowledge == FactKnowledge.unknown
      ? '$itemName entsorgt · Warenwert unbekannt.'
      : '$itemName entsorgt · Warenwert nicht bestätigt.';
}

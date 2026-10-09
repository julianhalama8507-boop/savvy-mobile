import '../../core/models/fact_knowledge.dart';
import 'models/inventory_models.dart';

/// SPEC-022A.3 — the exact snackbar copy for consume/discard, extracted as
/// pure functions so the truth rules ("never imply a Finance booking that
/// doesn't exist", "never present an unknown loss as a confirmed €0.00")
/// are directly unit-testable without pumping the whole Kitchen screen.

/// `POST /inventory/{ws}/{id}/consume` updates the stock and — only when
/// the backend reports one — a real household obligation. This states only
/// what actually occurred: the debt sentence appears iff [obligation] is
/// non-null (never inferred client-side, never for an unknown price).
String consumeMessage(String itemName, {HouseholdObligationNotice? obligation}) {
  final base = '$itemName verzehrt · Bestand aktualisiert.';
  if (obligation == null) return base;
  final euro = obligation.amountEur.toStringAsFixed(2).replaceAll('.', ',');
  return '$base Du schuldest ${obligation.creditorName} $euro €.';
}

/// Confirmation copy for "Verbrauch rückgängig machen".
const String reverseConsumptionConfirmTitle = 'Verbrauch rückgängig machen?';
const String reverseConsumptionConfirmBody =
    'Bestand und die dadurch entstandene WG-Abrechnung werden korrigiert. '
    'Der ursprüngliche Vorgang bleibt in der Historie erhalten.';

/// What a successful correction actually did — the money sentence appears
/// only when the backend reports a reversed debt.
String reversalMessage(ConsumptionReversalResult result) {
  if (result.replayed) return 'Dieser Verbrauch war bereits rückgängig gemacht.';
  final base = '${result.itemName} wiederhergestellt.';
  final debt = result.obligation;
  if (debt == null) return base;
  final euro = debt.amountEur.toStringAsFixed(2).replaceAll('.', ',');
  return '$base Abrechnung von $euro € korrigiert.';
}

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

// SPEC-023 — the exact snackbar copy for checkout/transfer-to-inventory,
// extracted as a pure function so the truth rule ("never imply a Finance
// booking that doesn't exist") is directly unit-testable without pumping
// the whole Shopping screen.

/// `POST /shopping/{ws}/{list_id}/transfer-to-fridge` only creates an
/// Inventory row and deletes the Shopping row (see
/// `savvy/domain/shopping/service.py::_stage_transfer` on the backend) — it
/// never writes to Finance/Expense/Ledger. The old copy ("... als
/// Inventar-Asset in den Finanzen gebucht") falsely implied a Finance
/// booking that never happens; this states only the real consequence.
String purchaseMessage(String itemName, double assetCost) =>
    '$itemName → Kühlschrank verschoben · ${assetCost.toStringAsFixed(2)} € Inventarwert erfasst.';

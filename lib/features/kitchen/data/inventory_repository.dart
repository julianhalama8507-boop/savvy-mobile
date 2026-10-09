import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../household/models/household_models.dart';
import '../models/inventory_models.dart';

/// Repository for the Kitchen / Inventory domain.
///
/// Endpoints (`savvy/domain/inventory/router.py`,
/// `savvy/domain/ai/router.py`):
///  * `GET    /inventory/{ws}`                  (soonest expiry first)
///  * `GET    /inventory/{ws}?owner=<id|household>`  (ownership filter)
///  * `GET    /inventory/{ws}/expiry-radar`     (critical items)
///  * `POST   /inventory/{ws}`                  (create)
///  * `PATCH  /inventory/{ws}/{id}`             (edit — SPEC-005 Goal 4)
///  * `DELETE /inventory/{ws}/{id}`             (remove; no side effects)
///  * `POST   /inventory/{ws}/{id}/consume`     body: `{amount}`
///  * `POST   /inventory/{ws}/{id}/discard`     body: `{as_waste}` (backend
///    also accepts an optional `amount` for a partial discard; this client
///    does not currently send one — see [discard] below)
///  * `POST   /ai/{ws}/kitchen-audit/extract`   body: `{transcript}`
///    (SPEC-021A: Kitchen Audit input — read-only structured extraction,
///    never a persisted write; see [runKitchenAudit] below)
///
/// Note on side effects: neither `consume` nor `discard` currently writes
/// to any Finance/budget or waste-history table on the backend — no such
/// canonical table exists yet in the active schema. Both only mutate the
/// item's persisted quantity (and delete the row once it reaches exactly
/// zero). `discard`'s `loss_eur` in the response is a real-time value
/// computed from the amount actually removed × its price, not a persisted
/// record. See `savvy/domain/inventory/service.py`'s module docstring on
/// the backend for the full rationale.
class InventoryRepository {
  const InventoryRepository(this._client);

  final ApiClient _client;

  /// [ownerFilter] accepts a user id as a string, or the literal
  /// `'household'` for items nobody in particular owns.
  Future<List<InventoryItem>> fetchInventory(String workspaceId,
      {String? ownerFilter}) async {
    final json = await _client.getList(
      '/inventory/$workspaceId',
      query: ownerFilter == null ? null : {'owner': ownerFilter},
    );
    return json
        .map((i) => InventoryItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  Future<List<ExpiryRadarItem>> fetchExpiryRadar(String workspaceId,
      {int daysAhead = 2}) async {
    final json = await _client.getList(
      '/inventory/$workspaceId/expiry-radar',
      query: {'days_ahead': daysAhead},
    );
    return json
        .map((i) => ExpiryRadarItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// Consumes [amount] of an item, reducing its persisted quantity by
  /// exactly that much (the item is removed once its quantity reaches
  /// zero). Returns the item snapshot with the updated residual amount.
  ///
  /// Consuming another member's item with a confirmed price also creates a
  /// real household obligation server-side (same transaction); the result
  /// carries it in [ConsumeResult.obligation]. It never debits a budget
  /// and creates nothing for own/household items or unknown prices.
  Future<ConsumeResult> consume(
      String workspaceId, int itemId, double amount) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId/$itemId/consume',
      body: {'amount': amount},
    );
    return ConsumeResult.fromJson(json);
  }

  /// Corrects a mistaken consumption (`POST
  /// /inventory/{ws}/consumptions/{eventId}/reverse`) with compensating
  /// events — the original consumption and any debt stay in the history.
  /// The backend restores the stock and, only if the consumption had created
  /// a real debt, reverses it; it answers 409 when that is no longer safe
  /// (e.g. the debt was already settled) and 403 for anyone but the member
  /// who consumed.
  Future<ConsumptionReversalResult> reverseConsumption(
      String workspaceId, int eventId) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId/consumptions/$eventId/reverse',
    );
    return ConsumptionReversalResult.fromJson(json);
  }

  /// Discards an item's entire remaining quantity, removing the row.
  /// With [asWaste] true, the response's `loss_eur` is a real-time value —
  /// the discarded amount × its price — computed at the moment of removal.
  ///
  /// This is NOT written to any Finance/waste-history table: no such
  /// canonical table exists in the active backend schema yet, so
  /// `loss_eur` is informational only and is not persisted anywhere the
  /// Finance screen reads from. (The backend also supports an optional
  /// partial `amount` on this endpoint; this method always discards the
  /// full remaining quantity, matching current Kitchen UX.)
  Future<DiscardResult> discard(String workspaceId, int itemId,
      {bool asWaste = true}) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId/$itemId/discard',
      body: {'as_waste': asWaste},
    );
    return DiscardResult.fromJson(json);
  }

  /// Quick-Add: creates a manual inventory item via `POST /inventory/{ws}`.
  ///
  /// SPEC-005 removed the old `null`-on-404 fallback. That pattern was
  /// written when the create endpoint was still unimplemented; keeping it
  /// meant a genuinely broken route was indistinguishable from a successful
  /// write, and the "persisted" item silently vanished on the next refresh.
  /// The endpoint exists — a 404 is now a real error and propagates.
  ///
  /// SPEC-022A.3 correction: the backend derives
  /// `storage_location_known`/`meal_prep_status_known` from whether the
  /// POST body actually contains `storage_location`/`is_meal_prep` at all
  /// (Pydantic v2 `model_fields_set`). [location]/[isMealPrep] are
  /// therefore nullable and OMITTED from the request when `null` — sending
  /// a compatibility default (e.g. `storage_location: "fridge"`) would
  /// falsely mark that fact as confirmed even though the caller never
  /// actually asked the user to confirm it.
  ///
  /// POL-57 pre-beta pass — [expirationDate]/[pricePerUnit] are now ALSO
  /// nullable, for the same epistemic-truth reason: the AI Kitchen Audit
  /// bootstrap flow ([InventoryController.confirmKitchenAuditCandidates])
  /// genuinely does not know a price or expiry for an extracted candidate,
  /// and inventing one (a fake "0.00 €" or a fake date) is exactly the
  /// fabrication the approved contract forbids. `expiration_date` is
  /// simply omitted when unknown (its own nullability already models
  /// "unknown" — see `InventoryItemCreate`'s docstring on the backend).
  /// `price_per_unit` is a non-nullable backend column with a `0.0`
  /// default — sending `null` would fail validation, so it must be
  /// OMITTED ENTIRELY (not sent as `0.0`) so the backend's own
  /// `price_per_unit_known` derivation (from whether the key was present
  /// at all) correctly records "unknown", not "confirmed zero". The
  /// existing Quick-Add form is unaffected — it still always collects and
  /// passes a real price/expiry, so it always sends both keys exactly as
  /// before.
  Future<InventoryItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    DateTime? expirationDate,
    required double amount,
    required String unit,
    double? pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation? location,
    bool? isMealPrep,
    String source = 'manual',
  }) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId',
      body: {
        'item_name': itemName,
        'category': category,
        if (expirationDate != null)
          'expiration_date': expirationDate.toIso8601String().split('T').first,
        'amount': amount,
        'unit': unit,
        if (pricePerUnit != null) 'price_per_unit': pricePerUnit,
        'source': source,
        if (location != null) 'storage_location': location.apiValue,
        if (isMealPrep != null) 'is_meal_prep': isMealPrep,
        ...ownership.toRequestJson(),
      },
    );
    return InventoryItem.fromJson(json);
  }

  /// SPEC-005 Goal 4: edits an existing fridge item.
  ///
  /// PATCH semantics — only the keys in [changes] are written, everything
  /// else keeps its server-side value. Use
  /// `InventoryItemEditDraft.toRequestJson` (SPEC-022A.3) for a full edit,
  /// or hand-roll a map for a single-field change.
  Future<InventoryItem> updateItem(
    String workspaceId,
    int itemId,
    Map<String, dynamic> changes,
  ) async {
    final json = await _client.patchObject(
      '/inventory/$workspaceId/$itemId',
      body: changes,
    );
    return InventoryItem.fromJson(json);
  }

  /// Removes an item outright, with no `loss_eur` figure returned.
  ///
  /// Deliberately distinct from [discard]: this is for correcting a typo
  /// or a mistaken entry, not a real-world "used up" or "thrown away"
  /// event — semantically different even though neither currently writes
  /// to a Finance/waste table on the backend.
  Future<void> deleteItem(String workspaceId, int itemId) =>
      _client.delete('/inventory/$workspaceId/$itemId');

  /// Sends a free-text (or transcribed voice) Kitchen Audit transcript to
  /// the AI Gateway's structured extraction endpoint
  /// (`savvy/domain/ai/router.py::extract_kitchen_audit`) and returns the
  /// resulting READ-ONLY candidates.
  ///
  /// SPEC-021A: this never persists Inventory — the response is proposal
  /// data only, for read-only display. See
  /// [KitchenAuditExtractionResult]/[KitchenAuditCandidate].
  Future<KitchenAuditExtractionResult> runKitchenAudit(
      String workspaceId, String transcript) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/kitchen-audit/extract',
      body: {'transcript': transcript},
    );
    return KitchenAuditExtractionResult.fromJson(json);
  }
}

final inventoryRepositoryProvider = Provider<InventoryRepository>(
  (ref) => InventoryRepository(ref.watch(apiClientProvider)),
);

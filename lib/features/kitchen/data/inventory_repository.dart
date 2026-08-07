import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../household/models/household_models.dart';
import '../models/inventory_models.dart';

/// Repository for the Kitchen / Inventory domain.
///
/// Endpoints (`savvy/api/v1/routers/inventory.py`, `routers/ai.py`):
///  * `GET    /inventory/{ws}`                  (soonest expiry first)
///  * `GET    /inventory/{ws}?owner=<id|household>`  (ownership filter)
///  * `GET    /inventory/{ws}/expiry-radar`     (critical items)
///  * `POST   /inventory/{ws}`                  (create)
///  * `PATCH  /inventory/{ws}/{id}`             (edit — SPEC-005 Goal 4)
///  * `DELETE /inventory/{ws}/{id}`             (remove without booking waste)
///  * `POST   /inventory/{ws}/{id}/consume`     body: `{amount}`
///  * `POST   /inventory/{ws}/{id}/discard`     body: `{as_waste}`
///  * `POST   /ai/{ws}/chat`                    (Kitchen Audit input)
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

  /// Consumes [amount] of an item — the moment the backend debits the budget
  /// (Asset-vs-Consumption engine). Returns the item snapshot with the
  /// updated residual amount.
  Future<InventoryItem> consume(
      String workspaceId, int itemId, double amount) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId/$itemId/consume',
      body: {'amount': amount},
    );
    return InventoryItem.fromJson(json);
  }

  /// Discards an item. With [asWaste] the residual value is synchronously
  /// logged as a loss in the Finance waste engine (Principle 3).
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
  Future<InventoryItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    required DateTime expirationDate,
    required double amount,
    required String unit,
    required double pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation location = StorageLocation.fridge,
    bool isMealPrep = false,
  }) async {
    final json = await _client.postObject(
      '/inventory/$workspaceId',
      body: {
        'item_name': itemName,
        'category': category,
        'expiration_date': expirationDate.toIso8601String().split('T').first,
        'amount': amount,
        'unit': unit,
        'price_per_unit': pricePerUnit,
        'source': 'manual',
        'storage_location': location.apiValue,
        'is_meal_prep': isMealPrep,
        ...ownership.toRequestJson(),
      },
    );
    return InventoryItem.fromJson(json);
  }

  /// SPEC-005 Goal 4: edits an existing fridge item.
  ///
  /// PATCH semantics — only the keys in [changes] are written, everything
  /// else keeps its server-side value. Use [InventoryItemDraft.toRequestJson]
  /// for a full edit, or hand-roll a map for a single-field change.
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

  /// Removes an item **without** booking waste.
  ///
  /// Deliberately distinct from [discard]: correcting a typo must not show
  /// up in the waste statistics or debit the budget.
  Future<void> deleteItem(String workspaceId, int itemId) =>
      _client.delete('/inventory/$workspaceId/$itemId');

  /// Sends a free-text (or transcribed voice) Kitchen Audit message to the
  /// AI orchestration endpoint and returns the deterministic reply.
  Future<KitchenAuditReply> runKitchenAudit(
      String workspaceId, String message) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/chat',
      body: {'message': message},
    );
    return KitchenAuditReply.fromJson(json);
  }
}

final inventoryRepositoryProvider = Provider<InventoryRepository>(
  (ref) => InventoryRepository(ref.watch(apiClientProvider)),
);

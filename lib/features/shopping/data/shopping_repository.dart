import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../household/models/household_models.dart';
import '../models/shopping_models.dart';

/// Repository for the Shopping domain.
///
/// Endpoints (backend `savvy/domain/shopping/router.py`, mounted without an
/// `/api/v1` prefix):
///  * `GET    /shopping/{ws}`                        (open list)
///  * `GET    /shopping/{ws}?owner=<id|household>`   (ownership filter)
///  * `GET    /shopping/{ws}/prioritized`            (list + urgency tags)
///  * `GET    /shopping/{ws}/plan`                   (plan summary)
///  * `POST   /shopping/{ws}/plan/apply`             (plan → list rows)
///  * `POST   /shopping/{ws}`                        (create)
///  * `PATCH  /shopping/{ws}/{list_id}`              (edit — SPEC-005 Goal 3)
///  * `PATCH  /shopping/{ws}/{list_id}/check`        (tick on/off)
///  * `DELETE /shopping/{ws}/{list_id}`              (remove entry)
///  * `POST   /shopping/{ws}/{list_id}/transfer-to-fridge`
///  * `POST   /shopping/{ws}/transfer-to-fridge`     (all checked)
///  * `POST   /shopping/{ws}/barcode-purchase`       (SPEC-018A: scan -> confirm -> one atomic purchase)
class ShoppingRepository {
  const ShoppingRepository(this._client);

  final ApiClient _client;

  Future<List<ShoppingItem>> fetchList(String workspaceId,
      {String? ownerFilter}) async {
    final json = await _client.getList(
      '/shopping/$workspaceId',
      query: ownerFilter == null ? null : {'owner': ownerFilter},
    );
    return json
        .map((i) => ShoppingItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// SPEC-006: the open list with every row urgency-tagged
  /// (`priority = today|later`), from `GET /shopping/{ws}/prioritized`.
  ///
  /// One round trip yields the same rows as [fetchList] plus the derived
  /// priority, so the screen can render "heute nötig" without a second call.
  Future<List<ShoppingItem>> fetchPrioritized(String workspaceId) async {
    final json = await _client.getObject('/shopping/$workspaceId/prioritized');
    return (json['items'] as List<dynamic>? ?? const [])
        .map((i) => ShoppingItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// SPEC-006 Goal 3: turn the simulated plan into concrete list rows via
  /// `POST /shopping/{ws}/plan/apply`. Idempotent per product key — products
  /// already on the list are skipped, so this is safe to tap repeatedly.
  Future<GenerateListResult> applyPlan(String workspaceId,
      {int days = 7}) async {
    final json = await _client.postObject(
      '/shopping/$workspaceId/plan/apply',
      query: {'days': days},
    );
    return GenerateListResult.fromJson(json);
  }

  Future<ShoppingPlanSummary> fetchPlan(String workspaceId,
      {int days = 7}) async {
    final json = await _client.getObject(
      '/shopping/$workspaceId/plan',
      query: {'days': days},
    );
    return ShoppingPlanSummary.fromJson(json);
  }

  /// Quick-Add: creates a manual shopping-list item.
  ///
  /// [estPrice] is the *total* the user typed. It used to be sent as
  /// `est_price`, a key `ShoppingItemCreate` did not declare — Pydantic
  /// dropped it silently and the backend overwrote the number with a
  /// catalog estimate. The schema now accepts the total explicitly and
  /// converts it to `price_per_unit = est_price / amount`.
  ///
  /// The old `null`-on-404 fallback is gone: the endpoint exists, so a 404
  /// is a genuine bug and must not masquerade as a successful write.
  Future<ShoppingItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    required double amount,
    required String unit,
    required double estPrice,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    final json = await _client.postObject(
      '/shopping/$workspaceId',
      body: {
        'item_name': itemName,
        'category': category,
        'amount': amount,
        'unit': unit,
        'est_price': estPrice,
        'reason': 'manual',
        ...ownership.toRequestJson(),
      },
    );
    return ShoppingItem.fromJson(json);
  }

  /// SPEC-005 Goal 3: edits an entry. PATCH semantics — only the supplied
  /// keys are written. `est_price` is recomputed server-side.
  Future<ShoppingItem> updateItem(
    String workspaceId,
    int listId,
    Map<String, dynamic> changes,
  ) async {
    final json = await _client.patchObject(
      '/shopping/$workspaceId/$listId',
      body: changes,
    );
    return ShoppingItem.fromJson(json);
  }

  Future<void> deleteItem(String workspaceId, int listId) =>
      _client.delete('/shopping/$workspaceId/$listId');

  /// Ticks an entry on or off. Returns the persisted row — the endpoint used
  /// to echo the request body, which meant the client could never tell a
  /// successful write from a no-op.
  Future<ShoppingItem> setChecked(
      String workspaceId, int listId, bool checked) async {
    final json = await _client.patchObject(
      '/shopping/$workspaceId/$listId/check',
      body: {'checked': checked},
    );
    return ShoppingItem.fromJson(json);
  }

  /// Checkout of a single bought item: moves it into inventory and logs its
  /// cost as an Inventory Asset (budget-neutral, Principle 3). Ownership is
  /// preserved by the backend.
  Future<TransferResult> transferOneToFridge(
      String workspaceId, int listId) async {
    final json = await _client
        .postObject('/shopping/$workspaceId/$listId/transfer-to-fridge');
    return TransferResult.fromJson(json);
  }

  /// Checkout of everything currently checked.
  Future<TransferResult> transferCheckedToFridge(String workspaceId) async {
    final json =
        await _client.postObject('/shopping/$workspaceId/transfer-to-fridge');
    return TransferResult.fromJson(json);
  }

  /// SPEC-013: hands an auto-generated row's buy quantity back to automatic
  /// recommendation control after the user previously overrode it — the
  /// next plan/apply will recompute it from the current shortfall +
  /// package profile.
  Future<ShoppingItem> resetProcurement(String workspaceId, int listId) async {
    final json = await _client
        .postObject('/shopping/$workspaceId/$listId/reset-procurement');
    return ShoppingItem.fromJson(json);
  }

  /// SPEC-013 (reachable package confirmation): confirms a package size
  /// FROM this Shopping item. The backend derives canonical product
  /// identity itself — this call never sends a product key or dimension,
  /// only what the user read off the packaging. Persists a reusable,
  /// workspace-scoped `ProcurementProfile` and, when this item is in
  /// automatic procurement mode, returns it with its buy quantity already
  /// recomputed from the new package size.
  Future<ShoppingItem> confirmPackageProfile(
    String workspaceId,
    int listId, {
    required double packageSize,
    required String packageUnit,
  }) async {
    final json = await _client.putObject(
      '/shopping/$workspaceId/$listId/package-profile',
      body: {'package_size': packageSize, 'package_unit': packageUnit},
    );
    return ShoppingItem.fromJson(json);
  }

  /// SPEC-017B/C: the workspace's configured minimum-stock targets — read
  /// by [ReserveProfilesScreen] (SPEC-017C) as its canonical list.
  Future<List<ReserveProfile>> fetchReserveProfiles(String workspaceId) async {
    final json = await _client.getList('/shopping/$workspaceId/reserve-profiles');
    return json
        .map((i) => ReserveProfile.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// SPEC-017B: explicit user confirmation of a minimum-stock target. Does
  /// NOT regenerate the Shopping list itself — the caller triggers the
  /// normal `plan/apply` regeneration flow afterwards (see
  /// `ShoppingController.setReserveProfile`).
  Future<ReserveProfile> upsertReserveProfile(
    String workspaceId, {
    required String productKey,
    required String dimension,
    required double reserveAmount,
    required String displayName,
  }) async {
    final json = await _client.putObject(
      '/shopping/$workspaceId/reserve-profiles',
      body: {
        'product_key': productKey,
        'dimension': dimension,
        'reserve_amount': reserveAmount,
        'display_name': displayName,
      },
    );
    return ReserveProfile.fromJson(json);
  }

  Future<void> deleteReserveProfile(String workspaceId, int profileId) =>
      _client.delete('/shopping/$workspaceId/reserve-profiles/$profileId');

  /// POL-57 P0D: resolves free-text product search into the canonical
  /// identity `upsertReserveProfile` needs — the real search step of
  /// "Was soll nie ausgehen?" (`ReserveProfilesScreen`'s create flow).
  /// Always resolvable (see the backend's `lookup_product` docstring): no
  /// "not found" response, only a more/less specific category/unit guess.
  Future<ProductLookup> lookupProduct(String workspaceId, String query) async {
    final json = await _client.getObject(
      '/shopping/$workspaceId/product-lookup',
      query: {'q': query},
    );
    return ProductLookup.fromJson(json);
  }

  /// SPEC-018A: scan -> user-confirmed purchase -> one atomic backend
  /// mutation (`POST /shopping/{ws}/barcode-purchase`). No separate
  /// create/check/transfer round trips — the backend performs all of that
  /// as one transaction and this call returns the canonical result.
  ///
  /// [idempotencyKey] must be the SAME value across retries of the same
  /// confirmed purchase attempt (the former barcode sheet, since removed,
  /// held one key per scan-confirm flow) — a fresh key is only ever
  /// generated for a new scan-confirm flow.
  /// [barcode] is informational only; the backend never re-resolves it
  /// against a product-lookup provider.
  Future<BarcodePurchaseResult> barcodePurchase(
    String workspaceId, {
    required String idempotencyKey,
    required String itemName,
    required double amount,
    required String unit,
    required double estPrice,
    String? barcode,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    final json = await _client.postObject(
      '/shopping/$workspaceId/barcode-purchase',
      body: {
        'idempotency_key': idempotencyKey,
        'item_name': itemName,
        'amount': amount,
        'unit': unit,
        'est_price': estPrice,
        if (barcode != null && barcode.isNotEmpty) 'barcode': barcode,
        ...ownership.toRequestJson(),
      },
    );
    return BarcodePurchaseResult.fromJson(json);
  }
}

final shoppingRepositoryProvider = Provider<ShoppingRepository>(
  (ref) => ShoppingRepository(ref.watch(apiClientProvider)),
);

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../auth/state/session_controller.dart';
import '../../household/models/household_models.dart';
import '../data/shopping_repository.dart';
import '../models/shopping_models.dart';

/// Combined view state for the Shopping screen (SPEC-003, Deliverable 2 —
/// extended by SPEC-006).
///
/// Two independent axes are derived here:
///  * [neededThisWeek] / [futureStock] — the SPEC-003 Smart List Split
///    ("Diese Woche benötigt" vs. "Vorrat & Langfristig", by backend
///    `reason == 'Rezept'`),
///  * [todayCount] — SPEC-006 urgency: how many open rows the backend flagged
///    as "heute nötig" (`priority == today`). Rows carry the flag individually
///    ([ShoppingItem.isNeededToday]) so the UI can badge them in place.
class ShoppingData {
  ShoppingData({required this.items, required this.plan})
      : neededThisWeek =
            items.where((i) => i.isNeededThisWeek).toList(growable: false),
        futureStock =
            items.where((i) => !i.isNeededThisWeek).toList(growable: false);

  final List<ShoppingItem> items;
  final ShoppingPlanSummary plan;

  final List<ShoppingItem> neededThisWeek;
  final List<ShoppingItem> futureStock;

  int get openCount => items.where((i) => !i.checked).length;

  /// SPEC-006: open items the backend flagged as "heute nötig".
  int get todayCount =>
      items.where((i) => !i.checked && i.isNeededToday).length;

  /// Estimated total haul price of the current list (footer summary).
  double get totalEstimate =>
      items.fold(0.0, (sum, i) => sum + i.estPrice);

  double get openEstimate => items
      .where((i) => !i.checked)
      .fold(0.0, (sum, i) => sum + i.estPrice);

  ShoppingData withItems(List<ShoppingItem> next) =>
      ShoppingData(items: next, plan: plan);
}

/// Loads the open shopping list + the 7-day plan summary in parallel and
/// owns the list mutations (add / edit / check / delete / checkout) with
/// full cross-domain sync.
class ShoppingController extends AutoDisposeAsyncNotifier<ShoppingData> {
  @override
  Future<ShoppingData> build() async {
    final repo = ref.watch(shoppingRepositoryProvider);
    final workspaceId = ref.watch(activeWorkspaceIdProvider);
    final results = await Future.wait<dynamic>([
      // SPEC-006: the prioritized list carries per-row urgency tags in one
      // round trip, so "heute nötig" is backend-derived, not a client guess.
      repo.fetchPrioritized(workspaceId),
      repo.fetchPlan(workspaceId, days: 7),
    ]);
    return ShoppingData(
      items: results[0] as List<ShoppingItem>,
      plan: results[1] as ShoppingPlanSummary,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading<ShoppingData>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  /// Replaces a single row in the current state without a round trip.
  ///
  /// Used after PATCH responses: the server already returned the canonical
  /// row, so re-fetching the whole list would be a wasted request and would
  /// make the list flicker.
  void _replace(ShoppingItem updated) {
    final previous = state.valueOrNull;
    if (previous == null) return;
    state = AsyncData(previous.withItems([
      for (final i in previous.items) i.id == updated.id ? updated : i,
    ]));
  }

  /// Quick-Add with Immediate State Propagation: the item is inserted into
  /// the local list instantly (optimistic, temp negative id), then persisted
  /// via `POST /shopping/{ws}`; on success all domains re-sync (Principle 3).
  /// Failures roll back and propagate.
  Future<void> addManualItem({
    required String itemName,
    required String category,
    required double amount,
    required String unit,
    required double estPrice,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    final previous = state.valueOrNull;
    final temp = ShoppingItem(
      id: -DateTime.now().millisecondsSinceEpoch,
      workspaceId: ref.read(activeWorkspaceIdProvider),
      userId: ref.read(activeUserIdProvider),
      itemName: itemName,
      category: category,
      amount: amount,
      unit: unit,
      estPrice: estPrice,
      reason: 'manual',
      pricePerUnit: amount <= 0 ? estPrice : estPrice / amount,
      checked: false,
      ownership: ownership,
      // A manually-created row has no independent SPEC-012 demand — the
      // real value comes back on the server response and replaces this
      // optimistic placeholder.
      requiredAmount: amount,
    );

    if (previous != null) {
      state = AsyncData(previous.withItems([...previous.items, temp]));
    }

    try {
      await ref.read(shoppingRepositoryProvider).addItem(
            ref.read(activeWorkspaceIdProvider),
            itemName: itemName,
            category: category,
            amount: amount,
            unit: unit,
            estPrice: estPrice,
            ownership: ownership,
          );
      await syncAllDomains(ref);
    } catch (_) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  /// SPEC-005 Goal 3 — edits an entry.
  ///
  /// The estimated total is derived from amount x unit price on the backend,
  /// so the footer ("GESCHÄTZTER HAUL") updates from the response instead of
  /// being recomputed independently on the client.
  Future<ShoppingItem> editItem(
      ShoppingItem item, ShoppingItemDraft draft) async {
    final updated = await ref
        .read(shoppingRepositoryProvider)
        .updateItem(ref.read(activeWorkspaceIdProvider), item.id, draft.toRequestJson());
    _replace(updated);
    return updated;
  }

  /// Ticks an entry on or off **without** buying it.
  ///
  /// Previously the only way to check something off was [purchase], which
  /// immediately moved the item into the fridge — so an accidental tap could
  /// not be undone and "abgehakt" and "gekauft" were the same thing. They
  /// are now separate actions.
  Future<ShoppingItem> toggleChecked(ShoppingItem item, bool checked) async {
    final updated = await ref
        .read(shoppingRepositoryProvider)
        .setChecked(ref.read(activeWorkspaceIdProvider), item.id, checked);
    _replace(updated);
    return updated;
  }

  /// Removes an entry from the list. Nothing is booked — the item was never
  /// bought.
  Future<void> deleteItem(ShoppingItem item) async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(previous.withItems(
        previous.items.where((i) => i.id != item.id).toList(),
      ));
    }
    try {
      await ref
          .read(shoppingRepositoryProvider)
          .deleteItem(ref.read(activeWorkspaceIdProvider), item.id);
    } catch (_) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  /// Checkout & Asset-Transfer: marks the item bought and immediately
  /// executes `POST /shopping/{ws}/{list_id}/transfer-to-fridge` — the item
  /// moves into inventory (keeping its owner) and its cost is logged as an
  /// Inventory Asset in Finance. Afterwards every domain refreshes.
  ///
  /// Returns the backend result so the UI can show the feedback toast.
  Future<TransferResult> purchase(ShoppingItem item) async {
    final repo = ref.read(shoppingRepositoryProvider);
    if (!item.checked) {
      await repo.setChecked(ref.read(activeWorkspaceIdProvider), item.id, true);
    }
    final result =
        await repo.transferOneToFridge(ref.read(activeWorkspaceIdProvider), item.id);
    await syncAllDomains(ref);
    return result;
  }

  /// Checkout of everything currently ticked.
  Future<TransferResult> purchaseAllChecked() async {
    final result = await ref
        .read(shoppingRepositoryProvider)
        .transferCheckedToFridge(ref.read(activeWorkspaceIdProvider));
    await syncAllDomains(ref);
    return result;
  }

  /// SPEC-013 — hands an auto-generated row's buy quantity back to
  /// automatic recommendation control after the user previously overrode
  /// it (see `ShoppingItemDraft.amount`'s doc).
  Future<ShoppingItem> resetProcurement(ShoppingItem item) async {
    final updated = await ref
        .read(shoppingRepositoryProvider)
        .resetProcurement(ref.read(activeWorkspaceIdProvider), item.id);
    _replace(updated);
    return updated;
  }

  /// SPEC-013 (reachable package confirmation) — confirms a package size
  /// FROM this item. Persists a reusable, workspace-scoped
  /// `ProcurementProfile` server-side and, when the item is in automatic
  /// procurement mode, returns it with its buy quantity already
  /// recomputed. Distinct from [editItem]: this teaches Savvy a REUSABLE
  /// package size, not a one-off purchase-quantity correction.
  Future<ShoppingItem> confirmPackageProfile(
    ShoppingItem item, {
    required double packageSize,
    required String packageUnit,
  }) async {
    final updated = await ref.read(shoppingRepositoryProvider).confirmPackageProfile(
          ref.read(activeWorkspaceIdProvider),
          item.id,
          packageSize: packageSize,
          packageUnit: packageUnit,
        );
    _replace(updated);
    return updated;
  }

  /// SPEC-017B/C — sets/updates the minimum-stock target for a canonical
  /// product/dimension. The ONE place `PUT /reserve-profiles` is called
  /// from — both [setReserveProfile] (from a `ShoppingItem`, via
  /// `ShoppingItemEditSheet`) and `ReserveProfilesScreen` (SPEC-017C, no
  /// `ShoppingItem` in scope — a profile can exist with no matching row)
  /// go through this single implementation, never a second direct PUT.
  /// Distinct from [editItem]: this teaches Savvy a REUSABLE household
  /// policy, not a one-off purchase-quantity correction (same shape as
  /// [confirmPackageProfile]'s own distinction). The profile mutation and
  /// list regeneration are two separate, composable steps — matching the
  /// backend's own convention — so this always finishes with a normal
  /// [applyPlanToList] regeneration + full domain resync.
  Future<void> setReserveProfileForProduct({
    required String productKey,
    required String dimension,
    required String displayName,
    required double reserveAmount,
  }) async {
    await ref.read(shoppingRepositoryProvider).upsertReserveProfile(
          ref.read(activeWorkspaceIdProvider),
          productKey: productKey,
          dimension: dimension,
          reserveAmount: reserveAmount,
          displayName: displayName,
        );
    await applyPlanToList();
  }

  /// SPEC-017B — thin wrapper for the `ShoppingItemEditSheet` caller, which
  /// only has a `ShoppingItem` in scope.
  Future<void> setReserveProfile(ShoppingItem item, double reserveAmount) =>
      setReserveProfileForProduct(
        productKey: item.productKey,
        dimension: item.dimension,
        displayName: item.itemName,
        reserveAmount: reserveAmount,
      );

  /// SPEC-017B/C — removes a minimum-stock target by its `ReserveProfile`
  /// id. The ONE place `DELETE /reserve-profiles/{id}` is called from —
  /// shared by [removeReserveProfile] and `ReserveProfilesScreen`.
  Future<void> removeReserveProfileById(int profileId) async {
    await ref
        .read(shoppingRepositoryProvider)
        .deleteReserveProfile(ref.read(activeWorkspaceIdProvider), profileId);
    await applyPlanToList();
  }

  /// SPEC-017B — thin wrapper for the `ShoppingItemEditSheet` caller. A
  /// no-op when none is configured (defensive: the edit sheet only shows
  /// "Entfernen" when [ShoppingItem.reserveProfileId] is non-null).
  Future<void> removeReserveProfile(ShoppingItem item) {
    final profileId = item.reserveProfileId;
    if (profileId == null) return Future<void>.value();
    return removeReserveProfileById(profileId);
  }

  /// SPEC-006 Goal 3 — materialises the shown plan into concrete list rows.
  ///
  /// Uses the same horizon as the plan summary on screen so the generated
  /// list matches what the user is looking at. Idempotent per product key:
  /// products already on the list are skipped by the backend, so tapping this
  /// twice never duplicates. Re-syncs every domain afterwards.
  Future<GenerateListResult> applyPlanToList() async {
    final days = state.valueOrNull?.plan.days ?? 7;
    final result = await ref
        .read(shoppingRepositoryProvider)
        .applyPlan(ref.read(activeWorkspaceIdProvider), days: days);
    await syncAllDomains(ref);
    return result;
  }

  /// SPEC-018A: the ONE command the barcode-purchase confirmation sheet
  /// calls. A single backend round trip performs the entire scan-confirmed
  /// purchase (Shopping row -> Inventory transfer) atomically server-side —
  /// this method never calls add/check/transfer separately, and never
  /// duplicates that business logic client-side.
  ///
  /// A `replayed: true` response (idempotent retry) is treated exactly like
  /// a fresh success — the domain sync below runs exactly once either way,
  /// for this one confirmed UI attempt.
  Future<BarcodePurchaseResult> purchaseByBarcode({
    required String idempotencyKey,
    required String itemName,
    required double amount,
    required String unit,
    required double estPrice,
    String? barcode,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    final result = await ref.read(shoppingRepositoryProvider).barcodePurchase(
          ref.read(activeWorkspaceIdProvider),
          idempotencyKey: idempotencyKey,
          itemName: itemName,
          amount: amount,
          unit: unit,
          estPrice: estPrice,
          barcode: barcode,
          ownership: ownership,
        );
    await syncAllDomains(ref);
    return result;
  }
}

final shoppingControllerProvider =
    AsyncNotifierProvider.autoDispose<ShoppingController, ShoppingData>(
        ShoppingController.new);

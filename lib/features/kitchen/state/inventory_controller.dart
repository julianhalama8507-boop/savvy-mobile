import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../../core/models/fact_knowledge.dart';
import '../../auth/state/session_controller.dart';
import '../../household/models/household_models.dart';
import '../data/inventory_repository.dart';
import '../models/inventory_edit_draft.dart';
import '../models/inventory_models.dart';

/// Which slice of the fridge the Kitchen screen is showing (SPEC-005).
///
/// Purely a client-side view selector; the actual filtering happens on the
/// backend (`GET /inventory/{ws}?owner=...`) so a WG with a large fridge
/// does not download everything to throw most of it away.
enum OwnerFilter {
  all('Alle'),
  mine('Meine'),
  household('Haushalt');

  const OwnerFilter(this.label);

  final String label;

  String? toQuery(int currentUserId) => switch (this) {
        OwnerFilter.all => null,
        OwnerFilter.mine => '$currentUserId',
        OwnerFilter.household => 'household',
      };
}

/// Selected owner filter. Lives outside the controller so changing it does
/// not tear down and rebuild the whole async state.
final ownerFilterProvider =
    NotifierProvider<OwnerFilterNotifier, OwnerFilter>(OwnerFilterNotifier.new);

class OwnerFilterNotifier extends Notifier<OwnerFilter> {
  @override
  OwnerFilter build() => OwnerFilter.all;

  void select(OwnerFilter filter) => state = filter;
}

/// Combined view state for the Kitchen screen (SPEC-003, Deliverable 1).
///
/// The three screen sections are derived here — not in widgets — so the UI
/// layer stays declarative:
///  * [radar]        → Expiry Radar (items expiring within 48h),
///  * [preparedMeals]→ pinned ready-to-eat leftovers (meal prep),
///  * [fridgeItems] / [pantryItems] / [openStorageItems] → categorized
///    remaining inventory.
///
/// SPEC-022A.3 truth-safe classification:
///  * [preparedMeals] only ever contains items whose meal-prep status is
///    actually [FactKnowledge.known] and `true` — an UNKNOWN or LEGACY
///    compatibility `false`/`true` is never treated as a confirmed fact
///    either way (it simply flows into the ordinary fridge/pantry/open
///    sections below like any other item, never hidden).
///  * an item whose storage is explicitly [FactKnowledge.unknown] is never
///    classified into [fridgeItems]/[pantryItems] from its compatibility
///    `location` value — it lands in [openStorageItems] instead ("Lagerort
///    offen"), never hidden.
///  * a [FactKnowledge.legacy] item (predates these markers — genuinely
///    unprovable, not explicitly unknown) keeps the pre-existing
///    compatibility grouping by raw `location`, to avoid a destructive UX
///    regression for all pre-migration inventory. Nothing about this
///    grouping ever upgrades a legacy row's knowledge state — see
///    [InventoryItemEditDraft] for why editing/saving cannot do that
///    either.
class KitchenData {
  KitchenData({required this.items, required this.radar})
      : preparedMeals = items
            .where(_isConfirmedPreparedMeal)
            .toList(growable: false),
        fridgeItems = items
            .where((i) =>
                !_isConfirmedPreparedMeal(i) &&
                i.storageKnowledge != FactKnowledge.unknown &&
                i.location == StorageLocation.fridge)
            .toList(growable: false),
        pantryItems = items
            .where((i) =>
                !_isConfirmedPreparedMeal(i) &&
                i.storageKnowledge != FactKnowledge.unknown &&
                i.location != StorageLocation.fridge)
            .toList(growable: false),
        openStorageItems = items
            .where((i) =>
                !_isConfirmedPreparedMeal(i) &&
                i.storageKnowledge == FactKnowledge.unknown)
            .toList(growable: false);

  final List<InventoryItem> items;
  final List<ExpiryRadarItem> radar;

  /// Pinned ready-to-eat leftovers — always shown before raw ingredients.
  final List<InventoryItem> preparedMeals;

  final List<InventoryItem> fridgeItems;
  final List<InventoryItem> pantryItems;

  /// Items with an explicitly UNKNOWN storage location — never guessed
  /// into fridge/pantry from a compatibility placeholder.
  final List<InventoryItem> openStorageItems;

  bool get isEmpty => items.isEmpty;

  static bool _isConfirmedPreparedMeal(InventoryItem i) =>
      i.mealPrepKnowledge == FactKnowledge.known && i.isPreparedMeal;
}

/// Loads inventory + 48h expiry radar in parallel and owns the mutations
/// (consume / discard / edit / delete) with full cross-domain sync
/// (Principle 3).
class InventoryController extends AutoDisposeAsyncNotifier<KitchenData> {
  @override
  Future<KitchenData> build() async {
    final repo = ref.watch(inventoryRepositoryProvider);
    final filter = ref.watch(ownerFilterProvider);
    final workspaceId = ref.watch(activeWorkspaceIdProvider);
    final results = await Future.wait<dynamic>([
      repo.fetchInventory(workspaceId,
          ownerFilter: filter.toQuery(ref.read(activeUserIdProvider))),
      repo.fetchExpiryRadar(workspaceId, daysAhead: 2),
    ]);
    return KitchenData(
      items: results[0] as List<InventoryItem>,
      radar: results[1] as List<ExpiryRadarItem>,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading<KitchenData>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  /// Swipe right → consumes the item's full remaining amount.
  ///
  /// `POST /inventory/{ws}/{id}/consume` reduces the stock and — when the
  /// consumer is not the owner and the item's price is confirmed — also
  /// creates a real household obligation (see `InventoryRepository
  /// .consume`). Afterwards every domain controller is refreshed
  /// (Principle 3), which is what makes that new obligation show up in
  /// Finance/Household immediately. Throws [ApiException] on failure — the
  /// caller shows the snackbar.
  Future<ConsumeResult> consume(InventoryItem item) async {
    final result = await ref
        .read(inventoryRepositoryProvider)
        .consume(ref.read(activeWorkspaceIdProvider), item.id, item.amount);
    await syncAllDomains(ref);
    return result;
  }

  /// "Rückgängig" right after a consumption: corrects it with compensating
  /// events (see [InventoryRepository.reverseConsumption]). Everything the
  /// consumption touched — stock, household balances, Finance, Today — is
  /// refreshed afterwards, even when the backend refuses, so the UI never
  /// keeps a stale picture. Throws [ApiException] on refusal (409 =
  /// no longer safely reversible).
  Future<ConsumptionReversalResult> reverseConsumption(int eventId) async {
    try {
      return await ref
          .read(inventoryRepositoryProvider)
          .reverseConsumption(ref.read(activeWorkspaceIdProvider), eventId);
    } finally {
      await syncAllDomains(ref);
    }
  }

  /// Swipe left → discards the item as waste.
  ///
  /// `POST /inventory/{ws}/{id}/discard` does NOT write to any Finance
  /// waste-history engine — no such canonical table exists in the active
  /// backend schema. Its `loss_eur` is a real-time, computed-not-persisted
  /// figure (see `InventoryRepository.discard`'s doc comment). All domains
  /// are still refreshed afterward so the reduced stock is reflected
  /// everywhere.
  Future<DiscardResult> discard(InventoryItem item) async {
    final result = await ref
        .read(inventoryRepositoryProvider)
        .discard(ref.read(activeWorkspaceIdProvider), item.id, asWaste: true);
    await syncAllDomains(ref);
    return result;
  }

  /// SPEC-005 Goal 4 — edits an item.
  ///
  /// The amount and the unit price feed the Inventory Asset Value, so a
  /// successful edit re-syncs every domain: Finance, Today and the shopping
  /// planner all have to see the corrected stock (Principle 3).
  ///
  /// SPEC-022A.3: [draft] is an [InventoryItemEditDraft], which already
  /// excludes any epistemic field the user did not actually touch/confirm
  /// — see that class's doc for why this must never be a blind, always-sent
  /// snapshot.
  Future<InventoryItem> editItem(
      InventoryItem item, InventoryItemEditDraft draft) async {
    final updated = await ref
        .read(inventoryRepositoryProvider)
        .updateItem(ref.read(activeWorkspaceIdProvider), item.id, draft.toRequestJson());
    await syncAllDomains(ref);
    return updated;
  }

  /// Re-assigns a single item to a member or to the household.
  ///
  /// Kept separate from [editItem] so the tile can offer a one-tap owner
  /// change without opening the full edit sheet.
  Future<InventoryItem> changeOwner(
      InventoryItem item, ItemOwnership ownership) async {
    final updated = await ref
        .read(inventoryRepositoryProvider)
        .updateItem(ref.read(activeWorkspaceIdProvider), item.id, ownership.toRequestJson());
    await refresh();
    return updated;
  }

  /// Deletes a mistyped item. Non-financial: no waste is booked, so the
  /// efficiency meter stays honest. Only the inventory list and the asset
  /// value change, hence a plain refresh instead of a full domain sync.
  Future<void> deleteItem(InventoryItem item) async {
    await ref
        .read(inventoryRepositoryProvider)
        .deleteItem(ref.read(activeWorkspaceIdProvider), item.id);
    await syncAllDomains(ref);
  }

  /// Quick-Add with Immediate State Propagation:
  ///
  ///  1. the new item is inserted into the local list *instantly*
  ///     (optimistic, temp negative id) — it appears in the Kitchen list,
  ///     the Expiry-Radar tile and the inventory asset value curve without
  ///     any refresh,
  ///  2. `POST /inventory/{ws}` persists it,
  ///  3. on success every domain re-syncs (Principle 3) so budget metrics
  ///     and shopping planning pick it up.
  ///
  /// On failure the optimistic insert is rolled back and the error is
  /// re-thrown. (SPEC-005 removed the old "404 means keep it locally"
  /// branch — a phantom item that survives only until the next refresh is
  /// worse than an honest error.)
  Future<void> addManualItem({
    required String itemName,
    required String category,
    required DateTime expirationDate,
    required double amount,
    required String unit,
    required double pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    final previous = state.valueOrNull;
    final temp = InventoryItem(
      id: -DateTime.now().millisecondsSinceEpoch,
      workspaceId: ref.read(activeWorkspaceIdProvider),
      userId: ref.read(activeUserIdProvider),
      itemName: itemName,
      category: category,
      expirationDate: expirationDate,
      amount: amount,
      pricePerUnit: pricePerUnit,
      icon: '📦',
      unit: unit,
      source: 'manual-local',
      location: StorageLocation.of(category),
      isPreparedMeal: false,
      ownership: ownership,
      // SPEC-022A.3: `pricePerUnit` is a real value the Quick-Add form
      // explicitly collected from the user, so this optimistic placeholder
      // may honestly claim it as known. `location`/`isPreparedMeal` above
      // are NOT user intent -- `StorageLocation.of(category)` is a
      // classification heuristic and `false` is a hardcoded default (this
      // form collects neither) -- so the placeholder must not masquerade
      // as canonical knowledge for those two. The real server response
      // (via `syncAllDomains` below) replaces this temporary item with the
      // actual, authoritative knowledge state within one round trip.
      priceKnowledge: FactKnowledge.known,
      storageKnowledge: FactKnowledge.unknown,
      mealPrepKnowledge: FactKnowledge.unknown,
    );

    if (previous != null) {
      // Unknown-expiry items (expirationDate == null) sort last — same
      // ordering the backend's list_inventory uses (SPEC-011F).
      final items = [...previous.items, temp]
        ..sort((a, b) {
          final ad = a.expirationDate;
          final bd = b.expirationDate;
          if (ad == null && bd == null) return 0;
          if (ad == null) return 1;
          if (bd == null) return -1;
          return ad.compareTo(bd);
        });
      final radar = [...previous.radar];
      final days = temp.daysUntilExpiry;
      // A newly-added item without a known expiry (not possible from this
      // manual-add form today, but the field is nullable) has nothing
      // honest to report on the radar — it is simply skipped, not guessed.
      if (days != null && days <= 2) {
        radar
          ..add(ExpiryRadarItem(
            id: temp.id,
            name: temp.itemName,
            days: days,
            amount: '${_trimAmount(amount)} $unit',
          ))
          ..sort((a, b) => a.days - b.days);
      }
      state = AsyncData(KitchenData(items: items, radar: radar));
    }

    try {
      await ref.read(inventoryRepositoryProvider).addItem(
            ref.read(activeWorkspaceIdProvider),
            itemName: itemName,
            category: category,
            expirationDate: expirationDate,
            amount: amount,
            unit: unit,
            pricePerUnit: pricePerUnit,
            ownership: ownership,
          );
      // Persisted server-side — pull the canonical state everywhere.
      await syncAllDomains(ref);
    } catch (_) {
      // Roll the optimistic insert back, then surface the error.
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  static String _trimAmount(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  /// Runs a free-text Kitchen Audit transcript through the AI Gateway's
  /// structured extraction endpoint.
  ///
  /// SPEC-021A: this is READ-ONLY — the backend never persists Inventory
  /// from this call (see `savvy/domain/ai/router.py`'s module docstring),
  /// so unlike every other mutation in this controller, no domain sync
  /// follows: there is no new canonical state to refresh anywhere.
  Future<KitchenAuditExtractionResult> runAudit(String transcript) {
    return ref
        .read(inventoryRepositoryProvider)
        .runKitchenAudit(ref.read(activeWorkspaceIdProvider), transcript);
  }

  /// POL-57 pre-beta pass — the Kitchen Audit's confirm step. Unlike
  /// [runAudit], this genuinely persists: each confirmed row becomes a
  /// real `POST /inventory/{ws}` call, with a genuinely unknown price/
  /// expiry OMITTED rather than invented (see
  /// [InventoryRepository.addItem]'s doc comment). No optimistic insert —
  /// several rows persist sequentially here, and a partial failure must
  /// never present an unsaved row as saved, so the UI only learns the
  /// truth once every call has actually finished.
  ///
  /// Real per-item quantity/unit are REQUIRED here (the one thing this
  /// flow does not leave genuinely unknown) — an `InventoryItem` with no
  /// quantity is not a representable stock fact at all (`amount` is a
  /// non-nullable, `>0` column), so the confirm screen always shows an
  /// editable starting quantity/unit for the user to correct rather than
  /// silently inventing one this method could accept unreviewed.
  Future<KitchenAuditConfirmResult> confirmKitchenAuditCandidates(
    List<ConfirmedKitchenAuditItem> items,
  ) async {
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final repo = ref.read(inventoryRepositoryProvider);
    var succeededCount = 0;
    final failedItemNames = <String>[];

    for (final item in items) {
      try {
        await repo.addItem(
          workspaceId,
          itemName: item.itemName,
          category: '📦 Sonstiges',
          amount: item.amount,
          unit: item.unit,
          source: 'manual',
        );
        succeededCount++;
      } catch (_) {
        failedItemNames.add(item.itemName);
      }
    }

    if (succeededCount > 0) {
      // syncAllDomains already re-syncs this controller (Principle 3, same
      // pattern as addManualItem above) — a separate refresh() call would
      // just be a redundant extra fetch.
      await syncAllDomains(ref);
    }

    return KitchenAuditConfirmResult(
      succeededCount: succeededCount,
      failedItemNames: failedItemNames,
    );
  }
}

/// One user-reviewed, edited-if-needed row the user explicitly confirmed
/// from a [KitchenAuditCandidate] — see
/// [InventoryController.confirmKitchenAuditCandidates].
class ConfirmedKitchenAuditItem {
  const ConfirmedKitchenAuditItem({
    required this.itemName,
    required this.amount,
    required this.unit,
  });

  final String itemName;
  final double amount;
  final String unit;
}

/// Result of confirming a batch of Kitchen Audit candidates — always
/// truthful about which rows actually persisted, so the sheet never
/// claims a partial failure as a full success.
class KitchenAuditConfirmResult {
  const KitchenAuditConfirmResult({
    required this.succeededCount,
    required this.failedItemNames,
  });

  final int succeededCount;
  final List<String> failedItemNames;

  bool get allSucceeded => failedItemNames.isEmpty;
}

final inventoryControllerProvider =
    AsyncNotifierProvider.autoDispose<InventoryController, KitchenData>(
        InventoryController.new);

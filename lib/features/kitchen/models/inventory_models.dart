/// Dart models mirroring the backend Pydantic schemas
/// `InventoryItemOut`, `ExpiryRadarEntry` and the `discard` response.
///
/// SPEC-005 change: `storage_location`, `is_meal_prep` and the ownership
/// triple now come from the API. The old client-side classification
/// heuristics are kept only as a *fallback* for payloads that predate the
/// SPEC-005 backend — see [StorageLocation.of] and [_mealPrepFallback].
library;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// Where an item is stored. Mirrors `inventory.storage_location`.
enum StorageLocation {
  fridge('fridge', 'Kühlschrank'),
  pantry('pantry', 'Vorrat & Staples'),
  freezer('freezer', 'Tiefkühler');

  const StorageLocation(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static StorageLocation fromApi(String? value) =>
      StorageLocation.values.firstWhere(
        (l) => l.apiValue == value,
        orElse: () => StorageLocation.pantry,
      );

  /// Legacy fallback, used only when the payload carries no
  /// `storage_location` (pre-SPEC-005 backend).
  ///
  /// Category taxonomy from `savvy/catalog.py` (`CATEGORIES`):
  /// cooled/fresh/frozen goods live in the fridge, everything else
  /// (Vorrat, Backwaren, Konserven, Getränke, Alkohol, Sonstiges)
  /// counts as pantry / staples.
  static StorageLocation of(String category) {
    final c = category.toLowerCase();
    const fridgeMarkers = [
      'kühlregal',
      'obst',
      'gemüse',
      'fleisch',
      'fisch',
      'käse',
      'aufschnitt',
      'tiefkühl',
    ];
    return fridgeMarkers.any(c.contains)
        ? StorageLocation.fridge
        : StorageLocation.pantry;
  }
}

/// SPEC-003 severity ramp for the 48h Expiry Radar:
/// `success` → `warning` → `error` as expiry approaches.
enum ExpirySeverity {
  ok(AppColors.success, 'noch OK'),
  soon(AppColors.warning, 'bald'),
  critical(AppColors.error, 'kritisch');

  const ExpirySeverity(this.color, this.label);

  final Color color;
  final String label;

  static ExpirySeverity forDays(int days) {
    if (days <= 0) return ExpirySeverity.critical;
    if (days == 1) return ExpirySeverity.soon;
    return ExpirySeverity.ok;
  }
}

/// Legacy meal-prep detection, used only when the payload has no
/// `is_meal_prep` flag.
bool _mealPrepFallback(String itemName, String category) {
  final n = itemName.toLowerCase();
  const markers = [
    'reste',
    'portion',
    'meal prep',
    'mealprep',
    'vorgekocht',
    'gekocht',
    'fertiggericht',
  ];
  return markers.any(n.contains) || category.contains('🍲');
}

/// Mirrors `InventoryItemOut`.
class InventoryItem {
  const InventoryItem({
    required this.id,
    required this.workspaceId,
    required this.userId,
    required this.itemName,
    required this.category,
    required this.expirationDate,
    required this.amount,
    required this.pricePerUnit,
    required this.icon,
    required this.unit,
    required this.source,
    required this.location,
    required this.isPreparedMeal,
    required this.ownership,
  });

  final int id;
  final String workspaceId;
  final int userId;
  final String itemName;
  final String category;

  /// SPEC-011F: nullable. `null` means genuinely unknown expiry — most
  /// commonly an item that came from Shopping, which tracks no expiry data
  /// at all. Never a value this client (or the backend) invents; a manual
  /// Kitchen add/edit still always collects and sends a real date via
  /// [InventoryItemDraft], so this is additive, not a behavior change for
  /// that flow.
  final DateTime? expirationDate;
  final double amount;
  final double pricePerUnit;
  final String icon;
  final String unit;
  final String source;

  /// From `storage_location` — no longer guessed from the category string.
  final StorageLocation location;

  /// From `is_meal_prep` — no longer guessed from the item name.
  final bool isPreparedMeal;

  /// SPEC-005: who this item belongs to inside the household.
  final ItemOwnership ownership;

  /// True when this item carries a real, known expiry date.
  bool get hasKnownExpiry => expirationDate != null;

  /// Whole days until expiry (negative = already expired). `null` when the
  /// expiry itself is unknown — callers must check [hasKnownExpiry] first
  /// rather than treating a missing date as "far away" or "today".
  int? get daysUntilExpiry {
    final expiry = expirationDate;
    if (expiry == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expiryDay = DateTime(expiry.year, expiry.month, expiry.day);
    return expiryDay.difference(today).inDays;
  }

  bool get isExpired {
    final days = daysUntilExpiry;
    return days != null && days < 0;
  }

  bool get isCritical {
    final days = daysUntilExpiry;
    return days != null && days >= 0 && days <= 2;
  }

  /// Total residual value of the item (amount × unit price).
  double get totalValue => amount * pricePerUnit;

  InventoryItem copyWith({
    String? itemName,
    String? category,
    DateTime? expirationDate,
    double? amount,
    double? pricePerUnit,
    String? unit,
    StorageLocation? location,
    bool? isPreparedMeal,
    ItemOwnership? ownership,
  }) =>
      InventoryItem(
        id: id,
        workspaceId: workspaceId,
        userId: userId,
        itemName: itemName ?? this.itemName,
        category: category ?? this.category,
        expirationDate: expirationDate ?? this.expirationDate,
        amount: amount ?? this.amount,
        pricePerUnit: pricePerUnit ?? this.pricePerUnit,
        icon: icon,
        unit: unit ?? this.unit,
        source: source,
        location: location ?? this.location,
        isPreparedMeal: isPreparedMeal ?? this.isPreparedMeal,
        ownership: ownership ?? this.ownership,
      );

  factory InventoryItem.fromJson(Map<String, dynamic> json) {
    final name = json['item_name'] as String? ?? '';
    final category = json['category'] as String? ?? '';
    return InventoryItem(
      id: _asInt(json['id']),
      workspaceId: json['workspace_id'] as String? ?? '',
      userId: _asInt(json['user_id']),
      itemName: name,
      category: category,
      expirationDate: json['expiration_date'] == null
          ? null
          : DateTime.parse(json['expiration_date'] as String),
      amount: _asDouble(json['amount']),
      pricePerUnit: _asDouble(json['price_per_unit']),
      icon: json['icon'] as String? ?? '📦',
      unit: json['unit'] as String? ?? 'Stk',
      source: json['source'] as String? ?? 'manual',
      location: json['storage_location'] == null
          ? StorageLocation.of(category)
          : StorageLocation.fromApi(json['storage_location'] as String?),
      isPreparedMeal: json['is_meal_prep'] as bool? ??
          _mealPrepFallback(name, category),
      ownership: ItemOwnership.fromJson(json),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspace_id': workspaceId,
        'user_id': userId,
        'item_name': itemName,
        'category': category,
        'expiration_date':
            expirationDate?.toIso8601String().split('T').first,
        'amount': amount,
        'price_per_unit': pricePerUnit,
        'icon': icon,
        'unit': unit,
        'source': source,
        'storage_location': location.apiValue,
        'is_meal_prep': isPreparedMeal,
        'owner_id': ownership.ownerId,
        'owner_name': ownership.ownerName,
        'visibility_tag': ownership.visibility.apiValue,
      };
}

/// The editable subset of an inventory item — what the edit sheet collects
/// and the repository turns into a PATCH body.
class InventoryItemDraft {
  const InventoryItemDraft({
    required this.itemName,
    required this.category,
    required this.expirationDate,
    required this.amount,
    required this.unit,
    required this.pricePerUnit,
    required this.location,
    required this.isPreparedMeal,
    required this.ownership,
  });

  final String itemName;
  final String category;

  /// SPEC-011F correction: nullable, matching [InventoryItem.expirationDate]
  /// — an item transferred in from Shopping may genuinely have no known
  /// expiry, and editing such an item must not require inventing one.
  final DateTime? expirationDate;
  final double amount;
  final String unit;
  final double pricePerUnit;
  final StorageLocation location;
  final bool isPreparedMeal;
  final ItemOwnership ownership;

  factory InventoryItemDraft.fromItem(InventoryItem item) =>
      InventoryItemDraft(
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        pricePerUnit: item.pricePerUnit,
        location: item.location,
        isPreparedMeal: item.isPreparedMeal,
        ownership: item.ownership,
      );

  /// [clearExpirationDate]: a plain `expirationDate ?? this.expirationDate`
  /// cannot distinguish "not provided, keep the current value" from
  /// "explicitly clear it back to unknown" — both collapse to Dart `null`
  /// as a parameter. This mirrors the same explicit-clear-flag convention
  /// [ItemOwnership.copyWith] already uses for `clearOwner` elsewhere in
  /// this codebase, so the model is internally correct even though no
  /// current UI sets `clearExpirationDate: true` — the backend's PATCH
  /// contract has no way to *act* on an explicit clear today (see
  /// [toRequestJson]), so exposing a "clear expiry" affordance in the edit
  /// sheet would be speculative UX with no real effect. If that contract
  /// changes, only the edit sheet needs to change to use this flag — the
  /// model already supports it correctly.
  InventoryItemDraft copyWith({
    String? itemName,
    String? category,
    DateTime? expirationDate,
    bool clearExpirationDate = false,
    double? amount,
    String? unit,
    double? pricePerUnit,
    StorageLocation? location,
    bool? isPreparedMeal,
    ItemOwnership? ownership,
  }) =>
      InventoryItemDraft(
        itemName: itemName ?? this.itemName,
        category: category ?? this.category,
        expirationDate: clearExpirationDate
            ? null
            : (expirationDate ?? this.expirationDate),
        amount: amount ?? this.amount,
        unit: unit ?? this.unit,
        pricePerUnit: pricePerUnit ?? this.pricePerUnit,
        location: location ?? this.location,
        isPreparedMeal: isPreparedMeal ?? this.isPreparedMeal,
        ownership: ownership ?? this.ownership,
      );

  /// PATCH body. `expiration_date` is included only when a real date is
  /// known — never a fabricated one. This is also exactly what the
  /// backend's PATCH contract already does with the key: `InventoryItemUpdate`
  /// treats every field as "only write what's actually sent", and
  /// `update_item` explicitly skips any field whose value is `None`
  /// (`savvy/domain/inventory/service.py`) — so an omitted key and an
  /// explicit `null` are already equivalent server-side today. Omitting is
  /// the more honest wire representation of "nothing to say about expiry
  /// here" and avoids implying a clear-semantics the backend doesn't
  /// actually implement.
  Map<String, dynamic> toRequestJson() {
    final expiry = expirationDate;
    return {
      'item_name': itemName,
      'category': category,
      if (expiry != null) 'expiration_date': expiry.toIso8601String().split('T').first,
      'amount': amount,
      'unit': unit,
      'price_per_unit': pricePerUnit,
      'storage_location': location.apiValue,
      'is_meal_prep': isPreparedMeal,
      ...ownership.toRequestJson(),
    };
  }
}

/// Mirrors `ExpiryRadarEntry` — the critical expiry radar list.
class ExpiryRadarItem {
  const ExpiryRadarItem({
    required this.id,
    required this.name,
    required this.days,
    required this.amount,
  });

  final int id;
  final String name;

  /// Days left until expiry.
  final int days;
  final String amount;

  ExpirySeverity get severity => ExpirySeverity.forDays(days);

  factory ExpiryRadarItem.fromJson(Map<String, dynamic> json) =>
      ExpiryRadarItem(
        id: _asInt(json['id']),
        name: json['name'] as String? ?? '',
        days: _asInt(json['days']),
        amount: json['amount'] as String? ?? '',
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'days': days, 'amount': amount};
}

/// Mirrors the response of `POST /inventory/{ws}/{id}/discard`:
/// `{item_id, wasted, loss_eur}` — the loss is synchronously booked
/// into the Finance waste engine on the backend (Principle 3).
class DiscardResult {
  const DiscardResult({
    required this.itemId,
    required this.wasted,
    required this.lossEur,
  });

  final int itemId;
  final bool wasted;
  final double lossEur;

  factory DiscardResult.fromJson(Map<String, dynamic> json) => DiscardResult(
        itemId: _asInt(json['item_id']),
        wasted: json['wasted'] as bool? ?? false,
        lossEur: _asDouble(json['loss_eur']),
      );

  Map<String, dynamic> toJson() =>
      {'item_id': itemId, 'wasted': wasted, 'loss_eur': lossEur};
}

/// Who a Kitchen Audit candidate might belong to — mirrors the backend's
/// closed `"household" | "private" | null` vocabulary
/// (`savvy/domain/ai/schemas.py::ExtractedItemOut.ownership_hint`).
///
/// SPEC-021A: only these two exact server strings ever map to a value.
/// `null` stays `null`, and — just as importantly — any *other* string the
/// server might ever send also becomes `null` rather than being silently
/// coerced into [household] or [private]. Guessing a specific ownership for
/// an unrecognized value would be exactly the kind of fabricated certainty
/// this contract exists to prevent.
enum KitchenAuditOwnershipHint {
  household,
  private;

  static KitchenAuditOwnershipHint? fromApi(String? value) => switch (value) {
        'household' => KitchenAuditOwnershipHint.household,
        'private' => KitchenAuditOwnershipHint.private,
        _ => null,
      };
}

/// One READ-ONLY candidate item from `POST
/// /ai/{ws}/kitchen-audit/extract` — mirrors
/// `savvy/domain/ai/schemas.py::ExtractedItemOut` exactly (SPEC-021A).
///
/// This is proposal data only: nothing behind this class ever writes to
/// Inventory. [quantity]/[unit]/[ownershipHint] are all genuinely nullable
/// — `null` means the backend could not honestly support that fact from
/// the transcript, never a value this client (or the backend) invented.
/// Never render a `null` here as `1`, `"Stk"` or `"Haushalt"`.
class KitchenAuditCandidate {
  const KitchenAuditCandidate({
    required this.itemName,
    this.quantity,
    this.unit,
    this.ownershipHint,
  });

  final String itemName;
  final double? quantity;
  final String? unit;
  final KitchenAuditOwnershipHint? ownershipHint;

  /// `item_name` is the one required field. A response missing it, or
  /// carrying a blank one, is a malformed 200 — this throws rather than
  /// silently producing an empty-name candidate the UI would have to
  /// paper over.
  factory KitchenAuditCandidate.fromJson(Map<String, dynamic> json) {
    final itemName = json['item_name'];
    if (itemName is! String || itemName.isEmpty) {
      throw const FormatException(
          'KitchenAuditCandidate: "item_name" is required and must be a '
          'non-empty string.');
    }
    final quantity = json['quantity'];
    final unit = json['unit'];
    return KitchenAuditCandidate(
      itemName: itemName,
      quantity: quantity == null ? null : (quantity as num).toDouble(),
      unit: unit == null ? null : unit as String,
      ownershipHint:
          KitchenAuditOwnershipHint.fromApi(json['ownership_hint'] as String?),
    );
  }
}

/// The READ-ONLY result of `POST /ai/{ws}/kitchen-audit/extract` — mirrors
/// `savvy/domain/ai/schemas.py::KitchenAuditExtractionOut` (SPEC-021A).
///
/// Replaces the old prose-shaped `KitchenAuditReply`/`AiChatReply`
/// assumption: the real active endpoint returns structured candidate
/// [items], not a `reply` string. Nothing here ever mutates Inventory —
/// see `InventoryController.runAudit` and `savvy/domain/ai/router.py`'s
/// module docstring for the read-only guarantee.
class KitchenAuditExtractionResult {
  const KitchenAuditExtractionResult({
    required this.items,
    required this.provider,
    required this.degraded,
    required this.requestId,
    this.errorCode,
    this.model,
  });

  final List<KitchenAuditCandidate> items;

  /// `openai` when the AI gateway answered, `local` when the deterministic
  /// engine did — either because no key is configured ([gatewayDisabled])
  /// or because the real provider failed and [degraded] is true.
  final String provider;

  /// True when the gateway was configured and tried, but the provider call
  /// failed — [items] then holds the conservative local fallback's result.
  final bool degraded;

  /// The gateway's machine-readable failure reason, when [degraded].
  final String? errorCode;

  /// The model that produced the answer, when the gateway actually answered.
  final String? model;

  /// Correlates this answer with the backend logs.
  final String requestId;

  /// True when the answer came from the LLM.
  bool get isAi => provider == 'openai';

  /// The gateway is switched off server-side (no `OPENAI_API_KEY`): the
  /// backend returns `provider: local` WITHOUT `degraded`, because nothing
  /// was attempted and nothing failed. Must never be presented as
  /// high-confidence AI extraction.
  bool get gatewayDisabled => !isAi && !degraded;

  /// `items`, `provider`, `degraded` and `request_id` are all required by
  /// the real backend contract — a supposedly-successful (200) response
  /// missing one of them is malformed, and this throws rather than
  /// silently substituting an empty items list, `"local"`, or an empty
  /// request id.
  factory KitchenAuditExtractionResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final provider = json['provider'];
    final degraded = json['degraded'];
    final requestId = json['request_id'];
    if (rawItems is! List ||
        provider is! String ||
        degraded is! bool ||
        requestId is! String) {
      throw const FormatException(
          'KitchenAuditExtractionResult: malformed extraction response — a '
          'required field was missing or had the wrong type.');
    }
    return KitchenAuditExtractionResult(
      items: rawItems
          .map((i) =>
              KitchenAuditCandidate.fromJson(i as Map<String, dynamic>))
          .toList(),
      provider: provider,
      degraded: degraded,
      errorCode: json['error_code'] as String?,
      model: json['model'] as String?,
      requestId: requestId,
    );
  }
}

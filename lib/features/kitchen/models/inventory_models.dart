/// Dart models mirroring the backend Pydantic schemas
/// `InventoryItemOut`, `ExpiryRadarEntry` and the `discard` response.
///
/// SPEC-005 change: `storage_location`, `is_meal_prep` and the ownership
/// triple now come from the API. The old client-side classification
/// heuristics are kept only as a *fallback* for payloads that predate the
/// SPEC-005 backend — see [StorageLocation.of] and [_mealPrepFallback].
library;

import 'package:flutter/material.dart';

import '../../../core/models/fact_knowledge.dart';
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

  /// Strict parse of a non-null `storage_location` wire value.
  ///
  /// SPEC-022A.3: an unsupported value is malformed data, not a legitimate
  /// unknown state (that is what `storage_location_known` is for) — this
  /// fails closed (throws) rather than silently defaulting to `pantry` or
  /// any other canonical location. Never call this with a null value; see
  /// [InventoryItem.fromJson] for how a genuinely missing key (a
  /// pre-SPEC-005 payload) is handled separately, before this is reached.
  static StorageLocation fromApi(String value) => StorageLocation.values
      .firstWhere(
        (l) => l.apiValue == value,
        orElse: () => throw FormatException(
          'StorageLocation.fromApi: unsupported storage_location value '
          '"$value".',
        ),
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
///
/// SPEC-022A.3: [priceKnowledge], [storageKnowledge] and
/// [mealPrepKnowledge] carry the backend's epistemic truth markers
/// (`price_per_unit_known`/`storage_location_known`/
/// `meal_prep_status_known`) alongside the existing wire-compatible
/// [pricePerUnit]/[location]/[isPreparedMeal] fields. Those compatibility
/// fields are never removed — the backend's `InventoryItemOut` keeps them
/// non-nullable for wire compatibility even when the real value is
/// unknown — but no truth-sensitive consumer may read them directly
/// anymore; use [confirmedPricePerUnit]/[confirmedTotalValue]/
/// [confirmedLocation]/[confirmedMealPrepStatus] instead, which return
/// `null` whenever the corresponding knowledge is not [FactKnowledge.known].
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
    required this.priceKnowledge,
    required this.storageKnowledge,
    required this.mealPrepKnowledge,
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
  /// `InventoryItemEditDraft`, so this is additive, not a behavior change
  /// for that flow.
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

  /// SPEC-022A.3 epistemic truth markers — see the class doc. Never used
  /// directly to decide whether to *display* [pricePerUnit]/[location]/
  /// [isPreparedMeal] as a fact; use the `confirmed*` getters below.
  final FactKnowledge priceKnowledge;
  final FactKnowledge storageKnowledge;
  final FactKnowledge mealPrepKnowledge;

  /// The real, confirmed price per unit, or `null` when [priceKnowledge]
  /// is not [FactKnowledge.known] — [pricePerUnit] alone (a compatibility
  /// placeholder when unknown) must never be presented as this fact.
  double? get confirmedPricePerUnit =>
      priceKnowledge == FactKnowledge.known ? pricePerUnit : null;

  /// `amount * pricePerUnit`, but only when the price is actually known —
  /// see [confirmedPricePerUnit]. Replaces the old unconditional
  /// `totalValue` getter, which presented an unknown/legacy compatibility
  /// price as a real euro figure.
  double? get confirmedTotalValue =>
      priceKnowledge == FactKnowledge.known ? amount * pricePerUnit : null;

  /// The real, confirmed storage location, or `null` when [storageKnowledge]
  /// is not [FactKnowledge.known].
  StorageLocation? get confirmedLocation =>
      storageKnowledge == FactKnowledge.known ? location : null;

  /// The real, confirmed meal-prep status, or `null` when
  /// [mealPrepKnowledge] is not [FactKnowledge.known]. `false` is a valid
  /// confirmed fact ("definitely not meal prep") and is returned as such,
  /// never conflated with "unknown".
  bool? get confirmedMealPrepStatus =>
      mealPrepKnowledge == FactKnowledge.known ? isPreparedMeal : null;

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
    FactKnowledge? priceKnowledge,
    FactKnowledge? storageKnowledge,
    FactKnowledge? mealPrepKnowledge,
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
        priceKnowledge: priceKnowledge ?? this.priceKnowledge,
        storageKnowledge: storageKnowledge ?? this.storageKnowledge,
        mealPrepKnowledge: mealPrepKnowledge ?? this.mealPrepKnowledge,
      );

  factory InventoryItem.fromJson(Map<String, dynamic> json) {
    final name = json['item_name'] as String? ?? '';
    final category = json['category'] as String? ?? '';
    final rawStorage = json['storage_location'];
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
      location: rawStorage == null
          ? StorageLocation.of(category)
          : StorageLocation.fromApi(rawStorage as String),
      isPreparedMeal: json['is_meal_prep'] as bool? ??
          _mealPrepFallback(name, category),
      ownership: ItemOwnership.fromJson(json),
      priceKnowledge: FactKnowledge.fromApi(json['price_per_unit_known']),
      storageKnowledge: FactKnowledge.fromApi(json['storage_location_known']),
      mealPrepKnowledge: FactKnowledge.fromApi(json['meal_prep_status_known']),
    );
  }

  /// SPEC-022A.3 correction: also serializes the three epistemic truth
  /// markers, mapping [FactKnowledge.known]/[.unknown]/[.legacy] back to
  /// the backend's own `true`/`false`/`null` wire contract (the exact
  /// inverse of [FactKnowledge.fromApi]) — without this, a JSON round-trip
  /// through this method silently degraded every item's knowledge to
  /// LEGACY (a missing key parses as legacy), even a genuinely KNOWN or
  /// UNKNOWN one.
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
        'price_per_unit_known': _toApi(priceKnowledge),
        'storage_location_known': _toApi(storageKnowledge),
        'meal_prep_status_known': _toApi(mealPrepKnowledge),
      };

  static bool? _toApi(FactKnowledge knowledge) => switch (knowledge) {
        FactKnowledge.known => true,
        FactKnowledge.unknown => false,
        FactKnowledge.legacy => null,
      };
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
/// `{item_id, wasted, loss_eur, loss_eur_known}`.
///
/// SPEC-022A.3 correction: [lossEur] is NOT booked into any Finance
/// waste-history table — no such canonical table exists in the active
/// backend schema (see `InventoryRepository.discard`'s doc comment). It is
/// a real-time, computed-not-persisted figure. [lossKnowledge] (from
/// `loss_eur_known`) says whether [lossEur] is actually a confirmed fact —
/// an UNKNOWN or LEGACY item price must never be presented as a real
/// "€0.00 loss"; use [confirmedLossEur] rather than [lossEur] directly.
/// A real household obligation created by one consume: the consumer now
/// owes [creditorName] [amountEur]. Only present when the backend created
/// one (someone else's item with a confirmed price) — `null` otherwise, and
/// never inferred client-side.
class HouseholdObligationNotice {
  const HouseholdObligationNotice({
    required this.amountEur,
    required this.creditorName,
  });

  final double amountEur;
  final String creditorName;

  factory HouseholdObligationNotice.fromJson(Map<String, dynamic> json) =>
      HouseholdObligationNotice(
        amountEur: _asDouble(json['amount_eur']),
        creditorName: json['creditor_name'] as String? ?? '',
      );
}

/// `POST /inventory/{ws}/{id}/consume`: the post-consume item snapshot plus
/// the household obligation this consumption created, if any.
class ConsumeResult {
  const ConsumeResult({required this.item, this.obligation, this.eventId});

  final InventoryItem item;
  final HouseholdObligationNotice? obligation;

  /// The factual consume event this call recorded — the handle
  /// `POST /inventory/{ws}/consumptions/{id}/reverse` needs to correct a
  /// mistaken consumption. Null only for a backend that predates it.
  final int? eventId;

  factory ConsumeResult.fromJson(Map<String, dynamic> json) {
    final raw = json['household_obligation'];
    return ConsumeResult(
      item: InventoryItem.fromJson(json),
      obligation: raw is Map<String, dynamic>
          ? HouseholdObligationNotice.fromJson(raw)
          : null,
      eventId: (json['inventory_event_id'] as num?)?.toInt(),
    );
  }
}

/// `POST /inventory/{ws}/consumptions/{id}/reverse`: a mistaken consumption
/// was corrected with compensating events (history is kept). [obligation] is
/// present only when the consumption had created a real debt that was
/// reversed with it; [replayed] is true when this exact correction had
/// already been made (nothing changed again).
class ConsumptionReversalResult {
  const ConsumptionReversalResult({
    required this.itemName,
    required this.restoredAmount,
    required this.unit,
    this.obligation,
    required this.replayed,
  });

  final String itemName;
  final double restoredAmount;
  final String unit;
  final ReversedObligationNotice? obligation;
  final bool replayed;

  factory ConsumptionReversalResult.fromJson(Map<String, dynamic> json) {
    final raw = json['obligation_reversed'];
    return ConsumptionReversalResult(
      itemName: json['item_name'] as String? ?? '',
      restoredAmount: _asDouble(json['restored_amount']),
      unit: json['unit'] as String? ?? '',
      obligation: raw is Map<String, dynamic>
          ? ReversedObligationNotice.fromJson(raw)
          : null,
      replayed: json['replayed'] as bool? ?? false,
    );
  }
}

class ReversedObligationNotice {
  const ReversedObligationNotice({
    required this.amountEur,
    required this.debtorName,
    required this.creditorName,
  });

  final double amountEur;
  final String debtorName;
  final String creditorName;

  factory ReversedObligationNotice.fromJson(Map<String, dynamic> json) =>
      ReversedObligationNotice(
        amountEur: _asDouble(json['amount_eur']),
        debtorName: json['debtor_name'] as String? ?? '',
        creditorName: json['creditor_name'] as String? ?? '',
      );
}

class DiscardResult {
  const DiscardResult({
    required this.itemId,
    required this.wasted,
    required this.lossEur,
    required this.lossKnowledge,
  });

  final int itemId;
  final bool wasted;
  final double lossEur;
  final FactKnowledge lossKnowledge;

  /// [lossEur] only when [lossKnowledge] is [FactKnowledge.known] —
  /// `null` for both UNKNOWN and LEGACY, so a caller can never accidentally
  /// present an unconfirmed compatibility `0.0` as a real loss.
  double? get confirmedLossEur =>
      lossKnowledge == FactKnowledge.known ? lossEur : null;

  factory DiscardResult.fromJson(Map<String, dynamic> json) => DiscardResult(
        itemId: _asInt(json['item_id']),
        wasted: json['wasted'] as bool? ?? false,
        lossEur: _asDouble(json['loss_eur']),
        lossKnowledge: FactKnowledge.fromApi(json['loss_eur_known']),
      );

  Map<String, dynamic> toJson() => {
        'item_id': itemId,
        'wasted': wasted,
        'loss_eur': lossEur,
        'loss_eur_known': switch (lossKnowledge) {
          FactKnowledge.known => true,
          FactKnowledge.unknown => false,
          FactKnowledge.legacy => null,
        },
      };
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

/// `GET /inventory/{ws}/match`: a SUGGESTION that a stock row is the product
/// just scanned (FPD-01 rule 2/6). [strong] only when this household bought
/// this exact barcode as that product; a weak candidate is a product-name match
/// that says nothing about flavour, ingredients or allergens. Listing it
/// deducts nothing.
class InventoryMatchCandidate {
  const InventoryMatchCandidate({
    required this.itemId,
    required this.itemName,
    required this.amount,
    required this.unit,
    required this.reason,
    required this.strong,
  });

  final int itemId;
  final String itemName;
  final double amount;
  final String unit;
  final String reason;
  final bool strong;

  /// The candidate's stock expressed in grams, or null when its unit is not a
  /// mass unit (ml / Stk can never be matched to grams without guessing).
  double? get amountInGrams => switch (unit.toLowerCase()) {
    'g' => amount,
    'kg' => amount * 1000,
    _ => null,
  };

  /// Grams -> this candidate's unit (g or kg only).
  double? gramsToUnit(double grams) => switch (unit.toLowerCase()) {
    'g' => grams,
    'kg' => grams / 1000,
    _ => null,
  };

  factory InventoryMatchCandidate.fromJson(Map<String, dynamic> json) =>
      InventoryMatchCandidate(
        itemId: (json['item_id'] as num).toInt(),
        itemName: json['item_name'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        unit: json['unit'] as String? ?? '',
        reason: json['reason'] as String? ?? '',
        strong: json['confidence'] == 'strong',
      );
}


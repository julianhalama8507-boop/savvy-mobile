/// Northstar shopping projection + finish contracts (backend Phase 4.5).
///
/// Strict, immutable parsing: a malformed payload throws [FormatException]
/// instead of producing invented defaults. Prices stay `null` when the backend
/// does not know them — they are never turned into `0`.
library;

enum NorthstarShoppingScope {
  personal('personal'),
  household('household');

  const NorthstarShoppingScope(this.wire);
  final String wire;

  static NorthstarShoppingScope parse(Object? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    throw FormatException('Unknown shopping scope: $raw');
  }
}

enum NorthstarShoppingUrgency {
  today('today'),
  tomorrow('tomorrow'),
  later('later'),
  unscheduled('unscheduled');

  const NorthstarShoppingUrgency(this.wire);
  final String wire;

  static NorthstarShoppingUrgency parse(Object? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    throw FormatException('Unknown shopping urgency: $raw');
  }
}

Map<String, dynamic> _map(Object? raw, String what) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  throw FormatException('$what must be an object');
}

String _string(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('Missing or invalid "$key"');
}

String? _optString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is String) return v;
  throw FormatException('Invalid "$key"');
}

double _number(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is num) return v.toDouble();
  throw FormatException('Missing or invalid "$key"');
}

double? _optNumber(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is num) return v.toDouble();
  throw FormatException('Invalid "$key"');
}

int _int(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is int) return v;
  if (v is num && v == v.roundToDouble()) return v.toInt();
  throw FormatException('Missing or invalid "$key"');
}

int? _optInt(Map<String, dynamic> j, String key) {
  if (j[key] == null) return null;
  return _int(j, key);
}

bool _bool(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is bool) return v;
  throw FormatException('Missing or invalid "$key"');
}

/// A flag the backend contract documents with a default: absent = that
/// default (the caller states it), present = must be a bool.
bool? _optBool(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is bool) return v;
  throw FormatException('Invalid "$key"');
}

/// Exact uncovered demand of one backend Need — what a finish may allocate.
class ProjectionAllocation {
  const ProjectionAllocation({
    required this.needId,
    required this.ownerId,
    required this.amount,
    required this.unit,
    this.presence = false,
    this.removable = false,
  });

  final String needId;

  /// `null` = household-owned.
  final int? ownerId;
  final double amount;
  final String unit;

  /// A PRESENCE need (a spice / small pantry item that is simply missing):
  /// buying the product at all satisfies it. [amount] / [unit] are then the
  /// authored culinary requirement, kept for the finish - never a purchase
  /// amount and never shown.
  final bool presence;

  /// The backend's display hint: the `remove_shopping_item` command would
  /// cancel THIS Need for the person (an open manual Need that is the
  /// household's or their own). It is never true for a plan/recipe-derived
  /// Need or another member's Need. Absent = `false`: nothing is offered.
  final bool removable;

  factory ProjectionAllocation.fromJson(Object? raw) {
    final j = _map(raw, 'allocation');
    return ProjectionAllocation(
      needId: _string(j, 'need_id'),
      ownerId: _optInt(j, 'owner_id'),
      amount: _number(j, 'amount'),
      unit: _string(j, 'unit'),
      presence: _optBool(j, 'presence') ?? false,
      removable: _optBool(j, 'removable') ?? false,
    );
  }
}

class NorthstarProjectionItem {
  const NorthstarProjectionItem({
    required this.projectionKey,
    required this.productKey,
    required this.displayName,
    required this.dimension,
    required this.unit,
    required this.requiredAmount,
    required this.inventoryCoveredAmount,
    required this.remainingAmount,
    required this.buyAmount,
    required this.packageSize,
    required this.packageUnit,
    required this.packagesToBuy,
    required this.estimatedPricePerUnit,
    required this.estimatedTotalPrice,
    required this.earliestNeededBy,
    required this.urgency,
    required this.householdTag,
    required this.allocations,
    this.presenceOnly = false,
    this.ingredientKind,
    this.priceSource,
    this.foodClassification,
  });

  final String projectionKey;
  final String productKey;
  final String displayName;
  final String dimension;
  final String unit;
  final double requiredAmount;
  final double inventoryCoveredAmount;
  final double remainingAmount;
  final double buyAmount;
  final double? packageSize;
  final String? packageUnit;
  final int? packagesToBuy;
  final double? estimatedPricePerUnit;
  final double? estimatedTotalPrice;
  final String? earliestNeededBy;
  final NorthstarShoppingUrgency urgency;
  final bool householdTag;
  final List<ProjectionAllocation> allocations;

  /// Every demand behind this row is a presence need: the row means ONE
  /// container of the product (`buyAmount == 1`, no package size). It is
  /// shown as "1 Packung", never as a gram / millilitre amount.
  final bool presenceOnly;

  /// `spice` | `pantry` for a presence-only row, else `null`.
  final String? ingredientKind;

  /// Where [estimatedTotalPrice] comes from: `catalog`, `user_estimate` (the
  /// person's own Quick Add estimate) or `null`. BOTH are estimates - the UI
  /// always shows them as "ca." and neither is ever sent as a paid price.
  final String? priceSource;

  /// `food` when the backend knows every Need behind this row is food (a recipe
  /// ingredient or an explicit food / pantry / spice kind); `null` = unknown.
  /// Never "not food": unknown stays unknown.
  final String? foodClassification;

  /// The backend already classifies this row as food: the finish derives
  /// `is_food` itself, so nothing is asked and nothing is sent.
  bool get isKnownFood => foodClassification == 'food';

  /// The confirmed package this row is bought in, or `false` when the package
  /// size is unknown (it is never assumed).
  bool get hasConfirmedPackage => packageSize != null && packagesToBuy != null;

  factory NorthstarProjectionItem.fromJson(Object? raw) {
    final j = _map(raw, 'projection item');
    final allocations = j['allocations'];
    if (allocations is! List) {
      throw const FormatException('Missing or invalid "allocations"');
    }
    return NorthstarProjectionItem(
      projectionKey: _string(j, 'projection_key'),
      productKey: _string(j, 'product_key'),
      displayName: _string(j, 'display_name'),
      dimension: _string(j, 'dimension'),
      unit: _string(j, 'unit'),
      requiredAmount: _number(j, 'required_amount'),
      inventoryCoveredAmount: _number(j, 'inventory_covered_amount'),
      remainingAmount: _number(j, 'remaining_amount'),
      buyAmount: _number(j, 'buy_amount'),
      packageSize: _optNumber(j, 'package_size'),
      packageUnit: _optString(j, 'package_unit'),
      packagesToBuy: _optInt(j, 'packages_to_buy'),
      estimatedPricePerUnit: _optNumber(j, 'estimated_price_per_unit'),
      estimatedTotalPrice: _optNumber(j, 'estimated_total_price'),
      earliestNeededBy: _optString(j, 'earliest_needed_by'),
      urgency: NorthstarShoppingUrgency.parse(j['urgency']),
      householdTag: _bool(j, 'household_tag'),
      allocations: List.unmodifiable(
        allocations.map(ProjectionAllocation.fromJson),
      ),
      presenceOnly: _optBool(j, 'presence_only') ?? false,
      ingredientKind: _optString(j, 'ingredient_kind'),
      priceSource: _optString(j, 'price_source'),
      foodClassification: _optString(j, 'food_classification'),
    );
  }
}

/// The answer of `POST /shopping/{ws}/needs`: the household Need a Quick Add
/// created (or, on a retry with the same key, the one it had already created).
class NorthstarManualNeed {
  const NorthstarManualNeed({
    required this.id,
    required this.productKey,
    required this.displayName,
    required this.amount,
    required this.unit,
    required this.ownerId,
    required this.visibilityTag,
    required this.estimatedTotalPrice,
    required this.replayed,
  });

  final String id;
  final String productKey;
  final String displayName;
  final double amount;
  final String unit;

  /// `null` = household-owned.
  final int? ownerId;
  final String visibilityTag;

  /// The person's own estimate for the whole amount - display-only, never a
  /// paid price.
  final double? estimatedTotalPrice;
  final bool replayed;

  factory NorthstarManualNeed.fromJson(Object? raw) {
    final j = _map(raw, 'manual need');
    return NorthstarManualNeed(
      id: _string(j, 'id'),
      productKey: _string(j, 'product_key'),
      displayName: _string(j, 'display_name'),
      amount: _number(j, 'amount'),
      unit: _string(j, 'unit'),
      ownerId: _optInt(j, 'owner_id'),
      visibilityTag: _string(j, 'visibility_tag'),
      estimatedTotalPrice: _optNumber(j, 'estimated_total_price'),
      replayed: _bool(j, 'replayed'),
    );
  }
}

/// Recommended shopping day as the backend derived it. Store opening hours
/// are only ever `open`/`closed` when a trusted provider is configured;
/// otherwise [storeAvailability] is `unknown` and nothing is assumed.
class NorthstarShoppingTiming {
  const NorthstarShoppingTiming({
    required this.recommendedDate,
    required this.basis,
    required this.storeAvailability,
  });

  /// ISO `yyyy-MM-dd`, `null` when there is nothing to recommend.
  final String? recommendedDate;

  /// `due_window` | `overdue_today` | `none`
  final String basis;

  /// `open` | `closed` | `unknown`
  final String storeAvailability;

  bool get hasRecommendation => basis != 'none' && recommendedDate != null;

  factory NorthstarShoppingTiming.fromJson(Object? raw) {
    final j = _map(raw, 'shopping_timing');
    final basis = _string(j, 'basis');
    if (!const {'due_window', 'overdue_today', 'none'}.contains(basis)) {
      throw FormatException('Unknown timing basis: $basis');
    }
    final availability = _string(j, 'store_availability');
    if (!const {'open', 'closed', 'unknown'}.contains(availability)) {
      throw FormatException('Unknown store availability: $availability');
    }
    return NorthstarShoppingTiming(
      recommendedDate: _optString(j, 'recommended_date'),
      basis: basis,
      storeAvailability: availability,
    );
  }
}

class NorthstarShoppingProjection {
  const NorthstarShoppingProjection({
    required this.workspaceId,
    required this.scope,
    required this.generatedAt,
    required this.items,
    required this.totalEstimatedCost,
    required this.estimatedCostComplete,
    required this.openNeedCount,
    required this.householdMemberCount,
    this.timing,
  });

  final String workspaceId;
  final NorthstarShoppingScope scope;
  final String generatedAt;
  final List<NorthstarProjectionItem> items;

  /// `null` whenever any price is unknown — never a partial sum.
  final double? totalEstimatedCost;
  final bool estimatedCostComplete;
  final int openNeedCount;
  final int householdMemberCount;

  /// `null` when the backend sent no timing (older server).
  final NorthstarShoppingTiming? timing;

  factory NorthstarShoppingProjection.fromJson(Object? raw) {
    final j = _map(raw, 'projection');
    final items = j['items'];
    if (items is! List) throw const FormatException('Missing "items"');
    return NorthstarShoppingProjection(
      workspaceId: _string(j, 'workspace_id'),
      scope: NorthstarShoppingScope.parse(j['scope']),
      generatedAt: _string(j, 'generated_at'),
      items: List.unmodifiable(items.map(NorthstarProjectionItem.fromJson)),
      totalEstimatedCost: _optNumber(j, 'total_estimated_cost'),
      estimatedCostComplete: _bool(j, 'estimated_cost_complete'),
      openNeedCount: _int(j, 'open_need_count'),
      householdMemberCount: _int(j, 'household_member_count'),
      timing: j['shopping_timing'] == null
          ? null
          : NorthstarShoppingTiming.fromJson(j['shopping_timing']),
    );
  }
}

class NorthstarFinishAllocation {
  const NorthstarFinishAllocation({required this.needId, required this.amount});

  final String needId;
  final double amount;

  Map<String, dynamic> toJson() => {'need_id': needId, 'amount': amount};
}

/// One confirmed purchase line.
///
/// Price truth: `price_per_unit` is ALWAYS `null` and [lineTotal] is ONLY what
/// the user explicitly confirmed they paid for this line. The projection's
/// estimate is an estimate - it is never sent as a price. Without a confirmed
/// price the line stays unpriced and the backend leaves Finance untouched.
class NorthstarFinishLine {
  const NorthstarFinishLine({
    required this.productKey,
    required this.displayName,
    required this.amount,
    required this.unit,
    required this.allocations,
    this.lineTotal,
    this.isFood,
  });

  /// [isFood] is the person's EXPLICIT answer for this trip and is sent ONLY
  /// with a confirmed price, and only for a row the backend does not already
  /// classify as food. Unknown is `null` and the key is omitted - it is never
  /// sent as `false`.
  factory NorthstarFinishLine.fromProjectionItem(
    NorthstarProjectionItem item, {
    double? confirmedLineTotal,
    bool? isFood,
  }) => NorthstarFinishLine(
    productKey: item.productKey,
    displayName: item.displayName,
    amount: item.buyAmount,
    unit: item.unit,
    allocations: [
      for (final a in item.allocations)
        NorthstarFinishAllocation(needId: a.needId, amount: a.amount),
    ],
    lineTotal: confirmedLineTotal,
    isFood: confirmedLineTotal != null && !item.isKnownFood ? isFood : null,
  );

  final String productKey;
  final String displayName;
  final double amount;
  final String unit;
  final List<NorthstarFinishAllocation> allocations;

  /// What the user confirmed they paid for the whole line (EUR), or `null`.
  final double? lineTotal;

  /// The person's explicit "Lebensmittel? Ja / Nein" for this trip, or `null`.
  final bool? isFood;

  Map<String, dynamic> toJson() => {
    'product_key': productKey,
    'display_name': displayName,
    'amount': amount,
    'unit': unit,
    'price_per_unit': null,
    // Cents-exact decimal string: the backend parses it as a Decimal.
    if (lineTotal != null) 'line_total': lineTotal!.toStringAsFixed(2),
    // Only an explicit answer; unknown is omitted, never `false`.
    if (isFood != null) 'is_food': isFood,
    'allocations': [for (final a in allocations) a.toJson()],
  };
}

/// FPD-02 rule 5-8: the user's EXPLICIT statement that some lines of this trip
/// are a shared cost. [participantMemberIds] are workspace member ids (at least
/// two; the payer only if they take part), [sharedLineIndexes] the 0-based
/// positions in the request's `lines`. Sent only when the person chose it -
/// nothing is shared by default, by household size or by who cooks.
class NorthstarFinishSplit {
  const NorthstarFinishSplit({
    required this.participantMemberIds,
    required this.sharedLineIndexes,
  });

  final List<String> participantMemberIds;
  final List<int> sharedLineIndexes;

  Map<String, dynamic> toJson() => {
    'participant_member_ids': participantMemberIds,
    'shared_line_indexes': sharedLineIndexes,
  };
}

class NorthstarFinishRequest {
  const NorthstarFinishRequest({
    required this.finishKey,
    required this.scope,
    required this.lines,
    this.split,
  });

  final String finishKey;
  final NorthstarShoppingScope scope;
  final List<NorthstarFinishLine> lines;

  /// Null = the previous behaviour (a personal expense, no debt).
  final NorthstarFinishSplit? split;

  Map<String, dynamic> toJson() => {
    'finish_key': finishKey,
    'scope': scope.wire,
    'lines': [for (final l in lines) l.toJson()],
    if (split != null) 'split': split!.toJson(),
  };
}

class NorthstarFulfilmentResult {
  const NorthstarFulfilmentResult({
    required this.needId,
    required this.amount,
    required this.unit,
    required this.replayed,
    required this.needStatus,
  });

  final String needId;
  final double amount;
  final String unit;
  final bool replayed;
  final String needStatus;

  factory NorthstarFulfilmentResult.fromJson(Object? raw) {
    final j = _map(raw, 'fulfilment');
    return NorthstarFulfilmentResult(
      needId: _string(j, 'need_id'),
      amount: _number(j, 'amount'),
      unit: _string(j, 'unit'),
      replayed: _bool(j, 'replayed'),
      needStatus: _string(j, 'need_status'),
    );
  }
}

class NorthstarFinishResult {
  const NorthstarFinishResult({
    required this.inventoryItemIds,
    required this.fulfilments,
    required this.replayed,
    this.purchaseId,
    this.foodExpenseId,
    this.foodExpenseAmount,
    this.pricedLineCount = 0,
    this.unpricedLineCount = 0,
  });

  final List<int> inventoryItemIds;
  final List<NorthstarFulfilmentResult> fulfilments;
  final bool replayed;

  /// The canonical purchase this trip produced.
  final String? purchaseId;

  /// The food expense booked from the CONFIRMED-price food lines; `null` when
  /// no confirmed food price exists (Finance was not touched).
  final String? foodExpenseId;
  final double? foodExpenseAmount;
  final int pricedLineCount;
  final int unpricedLineCount;

  factory NorthstarFinishResult.fromJson(Object? raw) {
    final j = _map(raw, 'finish result');
    final ids = j['inventory_item_ids'];
    final fulfilments = j['fulfilments'];
    if (ids is! List || ids.any((e) => e is! int)) {
      throw const FormatException('Invalid "inventory_item_ids"');
    }
    if (fulfilments is! List) {
      throw const FormatException('Invalid "fulfilments"');
    }
    return NorthstarFinishResult(
      inventoryItemIds: List.unmodifiable(ids.cast<int>()),
      fulfilments: List.unmodifiable(
        fulfilments.map(NorthstarFulfilmentResult.fromJson),
      ),
      replayed: _bool(j, 'replayed'),
      purchaseId: _optString(j, 'purchase_id'),
      foodExpenseId: _optString(j, 'food_expense_id'),
      foodExpenseAmount: _optNumber(j, 'food_expense_amount'),
      pricedLineCount: _optInt(j, 'priced_line_count') ?? 0,
      unpricedLineCount: _optInt(j, 'unpriced_line_count') ?? 0,
    );
  }
}

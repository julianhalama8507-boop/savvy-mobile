/// Dart models mirroring the backend Pydantic schemas
/// `ShoppingItemOut`, `ShoppingPlanItem`, `ShoppingPlanOut` and
/// `TransferResult`.
library;

import '../../household/models/household_models.dart';

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// SPEC-006: urgency bucket the backend derives from today's meal plan +
/// real stock + staple minimums. `today` = "heute nötig", `later` = "später".
/// `unknown` is the neutral state (e.g. rows from the plain list endpoint,
/// which does not compute urgency).
enum ShoppingPriority {
  today,
  later,
  unknown;

  static ShoppingPriority fromApi(String? value) {
    switch (value) {
      case 'today':
        return ShoppingPriority.today;
      case 'later':
        return ShoppingPriority.later;
      default:
        return ShoppingPriority.unknown;
    }
  }

  String? get apiValue => switch (this) {
        ShoppingPriority.today => 'today',
        ShoppingPriority.later => 'later',
        ShoppingPriority.unknown => null,
      };

  bool get isToday => this == ShoppingPriority.today;
}

/// POL-57 P2B: purely a display concept — never a new server field, never
/// persisted. See `ShoppingItem.source` for how it's derived.
enum ShoppingItemSource { plannedMeal, reserve, manual }

/// SPEC-013: distinguishes an auto-generated row's buy quantity from a
/// user's explicit correction — see `ShoppingItem.procurementMode`.
/// `manual` = a plain row with no automatic procurement concept.
enum ProcurementMode {
  manual,
  automatic,
  override_;

  static ProcurementMode fromApi(String? value) {
    switch (value) {
      case 'automatic':
        return ProcurementMode.automatic;
      case 'override':
        return ProcurementMode.override_;
      default:
        return ProcurementMode.manual;
    }
  }

  String get apiValue => switch (this) {
        ProcurementMode.manual => 'manual',
        ProcurementMode.automatic => 'automatic',
        ProcurementMode.override_ => 'override',
      };
}

/// Mirrors `ShoppingItemOut`.
class ShoppingItem {
  const ShoppingItem({
    required this.id,
    required this.workspaceId,
    required this.userId,
    required this.itemName,
    required this.category,
    required this.amount,
    required this.unit,
    required this.estPrice,
    required this.reason,
    required this.pricePerUnit,
    required this.checked,
    required this.ownership,
    this.priority = ShoppingPriority.unknown,
    required this.requiredAmount,
    this.packageSize,
    this.packageUnit,
    this.packagesToBuy,
    this.procurementMode = ProcurementMode.manual,
    this.reserveRequiredAmount = 0.0,
    this.reserveTarget,
    this.reserveProfileId,
    this.productKey = '',
    this.dimension = '',
  });

  final int id;
  final String workspaceId;
  final int userId;
  final String itemName;
  final String category;

  /// The actual BUY quantity — what gets transferred into Inventory
  /// verbatim. See [requiredAmount] for the raw, uncovered demand this row
  /// represents (SPEC-013).
  final double amount;
  final String unit;
  final double estPrice;
  final String reason;
  final double pricePerUnit;
  final bool checked;

  /// SPEC-005: who asked for this — carried over into the fridge item on
  /// checkout, so ownership does not evaporate at the till.
  final ItemOwnership ownership;

  /// SPEC-006: urgency the backend computed (`/shopping/{ws}/prioritized`).
  /// `unknown` when this row came from the plain list endpoint.
  final ShoppingPriority priority;

  /// SPEC-013: the raw demand this row represents. Equals [amount] for a
  /// plain manually-created row (no independent demand concept).
  final double requiredAmount;

  /// SPEC-013: the known package this row's buy quantity was rounded
  /// against — null when no trustworthy package size is known (never
  /// guessed server-side).
  final double? packageSize;
  final String? packageUnit;
  final int? packagesToBuy;

  /// SPEC-013: whether [amount] is the current automatic recommendation or
  /// a user override that must survive the next plan/apply.
  final ProcurementMode procurementMode;

  /// SPEC-017B: how much of [amount] is intentional minimum-stock
  /// (ReserveProfile) contribution still requiring procurement — a
  /// persisted snapshot from the backend, never derived client-side and
  /// never folded into [requiredAmount].
  final double reserveRequiredAmount;

  /// SPEC-017B: the currently CONFIGURED reserve target for this item's
  /// canonical product/dimension (read-only; null when no ReserveProfile
  /// exists) — independent of today's shortage, so the edit sheet can show
  /// what the user asked for even when it's currently fully satisfied.
  final double? reserveTarget;

  /// SPEC-017B: id of the configured `ReserveProfile`, if any — needed to
  /// call the DELETE endpoint without a separate lookup round trip.
  final int? reserveProfileId;

  /// SPEC-017B: this item's canonical product identity — needed to call
  /// the reserve-profile PUT endpoint (which keys on product/dimension)
  /// directly from the edit sheet, mirroring how `demand_key` already
  /// identifies a row server-side.
  final String productKey;
  final String dimension;

  /// SPEC-013: true when Savvy knows a real package size for this row —
  /// the UI can show "2 × 500 g" instead of "Packungsgröße unbekannt".
  bool get hasKnownPackage => packageSize != null && packagesToBuy != null;

  /// SPEC-017B: true when this row currently carries an intentional
  /// minimum-stock contribution — shown as "Mindestbestand", never as
  /// incidental leftover.
  bool get hasReserveContribution => reserveRequiredAmount > 1e-6;

  /// SPEC-017A, SPEC-017B-corrected: the leftover quantity that is NOT
  /// explained by an intentional minimum-stock target — never an
  /// intentional buffer, and no longer conflated with reserve (a reserve-
  /// inflated buy must never read as accidental "bleiben übrig"). Only
  /// meaningful when a real package size is known; [amount] always equals
  /// [requiredAmount] + [reserveRequiredAmount] otherwise, so this is 0 in
  /// that case too.
  double get packageSurplus {
    if (!hasKnownPackage) return 0.0;
    final raw = amount - requiredAmount - reserveRequiredAmount;
    return raw > 0 ? raw : 0.0;
  }

  /// True only for a real, displayable surplus — guards against showing
  /// "0 g bleiben übrig" for an exact package match or floating-point noise.
  bool get hasPackageSurplus => packageSurplus > 1e-6;

  /// SPEC-006: true when the backend flagged this as "heute nötig".
  bool get isNeededToday => priority.isToday;

  /// SPEC-003 Smart List Split: the backend planner tags items needed for
  /// the current meal plan with `reason == 'Rezept'` — those are urgent
  /// ("Diese Woche benötigt"); everything else ("Vorrat", "manual", …)
  /// belongs to "Vorrat & Langfristig".
  bool get isNeededThisWeek => reason.toLowerCase().startsWith('rezept');

  /// POL-57 P2B: "why is this on my list?" — reuses the exact two signals
  /// already established above, never a new server concept. A row can be
  /// both plan-driven AND reserve-topped-up at once (see
  /// `ShoppingGridCard._quantityLabel`'s "Pläne … · Mindestbestand +…"
  /// case); [plannedMeal] wins in that case as the more actionable fact —
  /// a concrete meal needs this — matching [isNeededThisWeek]'s own
  /// urgency-first framing.
  ShoppingItemSource get source {
    if (isNeededThisWeek) return ShoppingItemSource.plannedMeal;
    if (hasReserveContribution) return ShoppingItemSource.reserve;
    return ShoppingItemSource.manual;
  }

  ShoppingItem copyWith({
    String? itemName,
    String? category,
    double? amount,
    String? unit,
    double? estPrice,
    double? pricePerUnit,
    bool? checked,
    ItemOwnership? ownership,
    ShoppingPriority? priority,
  }) =>
      ShoppingItem(
        id: id,
        workspaceId: workspaceId,
        userId: userId,
        itemName: itemName ?? this.itemName,
        category: category ?? this.category,
        amount: amount ?? this.amount,
        unit: unit ?? this.unit,
        estPrice: estPrice ?? this.estPrice,
        reason: reason,
        pricePerUnit: pricePerUnit ?? this.pricePerUnit,
        checked: checked ?? this.checked,
        ownership: ownership ?? this.ownership,
        priority: priority ?? this.priority,
        requiredAmount: requiredAmount,
        packageSize: packageSize,
        packageUnit: packageUnit,
        packagesToBuy: packagesToBuy,
        procurementMode: procurementMode,
        reserveRequiredAmount: reserveRequiredAmount,
        reserveTarget: reserveTarget,
        reserveProfileId: reserveProfileId,
        productKey: productKey,
        dimension: dimension,
      );

  factory ShoppingItem.fromJson(Map<String, dynamic> json) => ShoppingItem(
        id: _asInt(json['id']),
        workspaceId: json['workspace_id'] as String? ?? '',
        userId: _asInt(json['user_id']),
        itemName: json['item_name'] as String? ?? '',
        category: json['category'] as String? ?? '',
        amount: _asDouble(json['amount']),
        unit: json['unit'] as String? ?? 'Stk',
        estPrice: _asDouble(json['est_price']),
        reason: json['reason'] as String? ?? '',
        pricePerUnit: _asDouble(json['price_per_unit']),
        checked: json['checked'] as bool? ?? false,
        ownership: ItemOwnership.fromJson(json),
        priority: ShoppingPriority.fromApi(json['priority'] as String?),
        requiredAmount: json['required_amount'] == null
            ? _asDouble(json['amount'])
            : _asDouble(json['required_amount']),
        packageSize:
            json['package_size'] == null ? null : _asDouble(json['package_size']),
        packageUnit: json['package_unit'] as String?,
        packagesToBuy: json['packages_to_buy'] == null
            ? null
            : _asInt(json['packages_to_buy']),
        procurementMode: ProcurementMode.fromApi(json['procurement_mode'] as String?),
        reserveRequiredAmount: _asDouble(json['reserve_required_amount']),
        reserveTarget: json['reserve_target'] == null
            ? null
            : _asDouble(json['reserve_target']),
        reserveProfileId: json['reserve_profile_id'] == null
            ? null
            : _asInt(json['reserve_profile_id']),
        productKey: json['product_key'] as String? ?? '',
        dimension: json['dimension'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspace_id': workspaceId,
        'user_id': userId,
        'item_name': itemName,
        'category': category,
        'amount': amount,
        'unit': unit,
        'est_price': estPrice,
        'reason': reason,
        'price_per_unit': pricePerUnit,
        'checked': checked,
        'owner_id': ownership.ownerId,
        'owner_name': ownership.ownerName,
        'visibility_tag': ownership.visibility.apiValue,
        'priority': priority.apiValue,
        'required_amount': requiredAmount,
        'package_size': packageSize,
        'package_unit': packageUnit,
        'packages_to_buy': packagesToBuy,
        'procurement_mode': procurementMode.apiValue,
        'reserve_required_amount': reserveRequiredAmount,
        'reserve_target': reserveTarget,
        'reserve_profile_id': reserveProfileId,
        'product_key': productKey,
        'dimension': dimension,
      };
}

/// Editable subset of a list entry — what the edit sheet collects.
///
/// Note there is no `estPrice` field: the backend derives `est_price` from
/// `amount * price_per_unit` on every write, so sending a total as well
/// would just be a second source of truth waiting to disagree.
class ShoppingItemDraft {
  const ShoppingItemDraft({
    required this.itemName,
    required this.category,
    required this.amount,
    required this.unit,
    required this.pricePerUnit,
    required this.ownership,
    this.requiredAmount,
  });

  final String itemName;
  final String category;

  /// The actual BUY quantity being edited. Editing this on an
  /// auto-generated row is the SPEC-013 manual-override correction path —
  /// the backend flips that row's `procurementMode` to `override` so a
  /// later plan/apply does not silently overwrite it again.
  final double amount;
  final String unit;
  final double pricePerUnit;
  final ItemOwnership ownership;

  /// SPEC-013: read-only context shown next to the editable [amount] field
  /// ("Benötigt: X") — never sent back to the server.
  final double? requiredAmount;

  /// Live preview of what the backend will compute.
  double get estimatedTotal => amount * pricePerUnit;

  factory ShoppingItemDraft.fromItem(ShoppingItem item) => ShoppingItemDraft(
        itemName: item.itemName,
        category: item.category,
        amount: item.amount,
        unit: item.unit,
        pricePerUnit: item.pricePerUnit,
        ownership: item.ownership,
        requiredAmount: item.requiredAmount,
      );

  ShoppingItemDraft copyWith({
    String? itemName,
    String? category,
    double? amount,
    String? unit,
    double? pricePerUnit,
    ItemOwnership? ownership,
  }) =>
      ShoppingItemDraft(
        itemName: itemName ?? this.itemName,
        category: category ?? this.category,
        amount: amount ?? this.amount,
        unit: unit ?? this.unit,
        pricePerUnit: pricePerUnit ?? this.pricePerUnit,
        ownership: ownership ?? this.ownership,
        requiredAmount: requiredAmount,
      );

  Map<String, dynamic> toRequestJson() => {
        'item_name': itemName,
        'category': category,
        'amount': amount,
        'unit': unit,
        'price_per_unit': pricePerUnit,
        ...ownership.toRequestJson(),
      };
}

/// Mirrors `ShoppingPlanItem` — one line of the generated shopping plan.
class ShoppingPlanEntry {
  const ShoppingPlanEntry({
    required this.key,
    required this.name,
    required this.icon,
    required this.cat,
    required this.unit,
    required this.amount,
    required this.est,
    required this.recipes,
    required this.meals,
    required this.reason,
    this.priority = ShoppingPriority.later,
    required this.requiredAmount,
    this.packageSize,
    this.packageUnit,
    this.packagesToBuy,
  });

  final String key;
  final String name;
  final String icon;
  final String cat;

  /// SPEC-013: `amount`/`unit` remain the PROCUREMENT recommendation (the
  /// buy quantity, package-rounded when a package size is known).
  final String unit;
  final double amount;
  final double est;
  final List<String> recipes;
  final int meals;
  final String reason;

  /// SPEC-006: whether this plan line is also needed today.
  final ShoppingPriority priority;

  /// SPEC-013: the raw SPEC-012 shortfall this line represents — always
  /// preserved alongside [amount] so the UI can show both numbers.
  final double requiredAmount;
  final double? packageSize;
  final String? packageUnit;
  final int? packagesToBuy;

  bool get hasKnownPackage => packageSize != null && packagesToBuy != null;

  factory ShoppingPlanEntry.fromJson(Map<String, dynamic> json) =>
      ShoppingPlanEntry(
        key: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
        icon: json['icon'] as String? ?? '🛒',
        cat: json['cat'] as String? ?? '',
        unit: json['unit'] as String? ?? 'Stk',
        amount: _asDouble(json['amount']),
        est: _asDouble(json['est']),
        recipes: (json['recipes'] as List<dynamic>? ?? const [])
            .map((r) => r as String)
            .toList(),
        meals: _asInt(json['meals']),
        reason: json['reason'] as String? ?? '',
        priority: ShoppingPriority.fromApi(json['priority'] as String?),
        requiredAmount: json['required_amount'] == null
            ? _asDouble(json['amount'])
            : _asDouble(json['required_amount']),
        packageSize:
            json['package_size'] == null ? null : _asDouble(json['package_size']),
        packageUnit: json['package_unit'] as String?,
        packagesToBuy: json['packages_to_buy'] == null
            ? null
            : _asInt(json['packages_to_buy']),
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'name': name,
        'icon': icon,
        'cat': cat,
        'unit': unit,
        'amount': amount,
        'est': est,
        'recipes': recipes,
        'meals': meals,
        'reason': reason,
        'priority': priority.apiValue,
        'required_amount': requiredAmount,
        'package_size': packageSize,
        'package_unit': packageUnit,
        'packages_to_buy': packagesToBuy,
      };
}

/// Mirrors `ShoppingPlanOut` — the shopping summary.
class ShoppingPlanSummary {
  const ShoppingPlanSummary({
    required this.days,
    required this.items,
    required this.plannedMeals,
    required this.makeableMeals,
    required this.totalCost,
    required this.plannedKcal,
    required this.kcalTarget,
    required this.kcalPct,
    required this.budgetRemaining,
    required this.fitsBudget,
  });

  final int days;
  final List<ShoppingPlanEntry> items;
  final int plannedMeals;
  final int makeableMeals;
  final double totalCost;
  final int plannedKcal;
  final int kcalTarget;
  final double kcalPct;
  final double budgetRemaining;
  final bool fitsBudget;

  factory ShoppingPlanSummary.fromJson(Map<String, dynamic> json) =>
      ShoppingPlanSummary(
        days: _asInt(json['days']),
        items: (json['items'] as List<dynamic>? ?? const [])
            .map((i) => ShoppingPlanEntry.fromJson(i as Map<String, dynamic>))
            .toList(),
        plannedMeals: _asInt(json['planned_meals']),
        makeableMeals: _asInt(json['makeable_meals']),
        totalCost: _asDouble(json['total_cost']),
        plannedKcal: _asInt(json['planned_kcal']),
        kcalTarget: _asInt(json['kcal_target']),
        kcalPct: _asDouble(json['kcal_pct']),
        budgetRemaining: _asDouble(json['budget_remaining']),
        fitsBudget: json['fits_budget'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'days': days,
        'items': items.map((i) => i.toJson()).toList(),
        'planned_meals': plannedMeals,
        'makeable_meals': makeableMeals,
        'total_cost': totalCost,
        'planned_kcal': plannedKcal,
        'kcal_target': kcalTarget,
        'kcal_pct': kcalPct,
        'budget_remaining': budgetRemaining,
        'fits_budget': fitsBudget,
      };
}

/// SPEC-017B: mirrors `ReserveProfileOut` — the configured minimum-stock
/// target for one canonical (product_key, dimension) pair.
class ReserveProfile {
  const ReserveProfile({
    required this.id,
    required this.workspaceId,
    required this.productKey,
    required this.dimension,
    required this.reserveAmount,
    required this.displayName,
  });

  final int id;
  final String workspaceId;
  final String productKey;
  final String dimension;
  final double reserveAmount;
  final String displayName;

  /// SPEC-017C: the fixed canonical unit for this profile's dimension —
  /// mirrors the backend's own `procurement.canonical_unit_for_dimension`
  /// exactly. Never a conversion (no g→kg, no ml→l) — the persisted
  /// `reserveAmount` is already in this unit.
  String get canonicalUnit => switch (dimension) {
        'mass' => 'g',
        'volume' => 'ml',
        'count' => 'Stk',
        _ => dimension,
      };

  factory ReserveProfile.fromJson(Map<String, dynamic> json) => ReserveProfile(
        id: _asInt(json['id']),
        workspaceId: json['workspace_id'] as String? ?? '',
        productKey: json['product_key'] as String? ?? '',
        dimension: json['dimension'] as String? ?? '',
        reserveAmount: _asDouble(json['reserve_amount']),
        displayName: json['display_name'] as String? ?? '',
      );
}

/// POL-57 P0D: a resolved canonical product identity — mirrors
/// `ProductLookupOut`, the response of `GET /shopping/{ws}/product-lookup`.
/// This is the real search step behind "Was soll nie ausgehen?": it never
/// invents a catalog match, only exposes the SAME deterministic resolution
/// (`product_key`/`dimension`) the backend already uses for every other
/// Shopping/Inventory write, so a brand-new Reserve Profile can be created
/// for a product with no existing Shopping/Inventory row at all.
class ProductLookup {
  const ProductLookup({
    required this.productKey,
    required this.dimension,
    required this.canonicalUnit,
    required this.displayName,
    required this.category,
    required this.icon,
  });

  final String productKey;
  final String dimension;
  final String canonicalUnit;
  final String displayName;
  final String category;
  final String icon;

  factory ProductLookup.fromJson(Map<String, dynamic> json) => ProductLookup(
        productKey: json['product_key'] as String? ?? '',
        dimension: json['dimension'] as String? ?? '',
        canonicalUnit: json['canonical_unit'] as String? ?? '',
        displayName: json['display_name'] as String? ?? '',
        category: json['category'] as String? ?? '',
        icon: json['icon'] as String? ?? '',
      );
}

/// Mirrors `TransferResult` — response of the checkout endpoints
/// `POST /shopping/{ws}/transfer-to-fridge` and
/// `POST /shopping/{ws}/{list_id}/transfer-to-fridge`.
///
/// `asset_cost` is the value moved into the Inventory Asset —
/// explicitly NOT a budget debit (Asset-vs-Consumption engine).
class TransferResult {
  const TransferResult({required this.transferred, required this.assetCost});

  final int transferred;
  final double assetCost;

  factory TransferResult.fromJson(Map<String, dynamic> json) =>
      TransferResult(
        transferred: _asInt(json['transferred']),
        assetCost: _asDouble(json['asset_cost']),
      );

  Map<String, dynamic> toJson() =>
      {'transferred': transferred, 'asset_cost': assetCost};
}

/// SPEC-018A: mirrors `BarcodePurchaseResult` — the response of
/// `POST /shopping/{ws}/barcode-purchase`. `replayed` distinguishes a fresh
/// purchase from an idempotent retry replay — both are a success from the
/// UI's point of view (see `ShoppingController.purchaseByBarcode`).
class BarcodePurchaseResult {
  const BarcodePurchaseResult({
    required this.transferred,
    required this.assetCost,
    required this.inventoryItemId,
    required this.replayed,
  });

  final int transferred;
  final double assetCost;
  final int inventoryItemId;
  final bool replayed;

  factory BarcodePurchaseResult.fromJson(Map<String, dynamic> json) =>
      BarcodePurchaseResult(
        transferred: _asInt(json['transferred']),
        assetCost: _asDouble(json['asset_cost']),
        inventoryItemId: _asInt(json['inventory_item_id']),
        replayed: json['replayed'] as bool? ?? false,
      );
}

/// Mirrors `GenerateListResult` — the response of
/// `POST /shopping/{ws}/plan/apply`, which materialises the simulated plan
/// into concrete list rows (idempotent per product key).
class GenerateListResult {
  const GenerateListResult({
    required this.days,
    required this.created,
    required this.createdCount,
    required this.skippedCount,
    required this.totalCost,
  });

  final int days;
  final List<ShoppingItem> created;
  final int createdCount;

  /// Products already on the list, left untouched.
  final int skippedCount;
  final double totalCost;

  factory GenerateListResult.fromJson(Map<String, dynamic> json) =>
      GenerateListResult(
        days: _asInt(json['days']),
        created: (json['created'] as List<dynamic>? ?? const [])
            .map((i) => ShoppingItem.fromJson(i as Map<String, dynamic>))
            .toList(),
        createdCount: _asInt(json['created_count']),
        skippedCount: _asInt(json['skipped_count']),
        totalCost: _asDouble(json['total_cost']),
      );
}

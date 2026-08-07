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
  });

  final int id;
  final String workspaceId;
  final int userId;
  final String itemName;
  final String category;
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

  /// SPEC-006: true when the backend flagged this as "heute nötig".
  bool get isNeededToday => priority.isToday;

  /// SPEC-003 Smart List Split: the backend planner tags items needed for
  /// the current meal plan with `reason == 'Rezept'` — those are urgent
  /// ("Diese Woche benötigt"); everything else ("Vorrat", "manual", …)
  /// belongs to "Vorrat & Langfristig".
  bool get isNeededThisWeek => reason.toLowerCase().startsWith('rezept');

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
  });

  final String itemName;
  final String category;
  final double amount;
  final String unit;
  final double pricePerUnit;
  final ItemOwnership ownership;

  /// Live preview of what the backend will compute.
  double get estimatedTotal => amount * pricePerUnit;

  factory ShoppingItemDraft.fromItem(ShoppingItem item) => ShoppingItemDraft(
        itemName: item.itemName,
        category: item.category,
        amount: item.amount,
        unit: item.unit,
        pricePerUnit: item.pricePerUnit,
        ownership: item.ownership,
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
  });

  final String key;
  final String name;
  final String icon;
  final String cat;
  final String unit;
  final double amount;
  final double est;
  final List<String> recipes;
  final int meals;
  final String reason;

  /// SPEC-006: whether this plan line is also needed today.
  final ShoppingPriority priority;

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

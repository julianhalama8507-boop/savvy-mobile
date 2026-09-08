import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/models/inventory_value_summary.dart';

/// SPEC-022A.3 mandatory scenarios 11-15 — the truth-aware aggregate value
/// summary that replaces a blind sum of `InventoryItem.totalValue`.
void main() {
  InventoryItem item({
    required Object? priceKnown,
    double pricePerUnit = 0.0,
    double amount = 1.0,
  }) =>
      InventoryItem.fromJson({
        'id': 1,
        'workspace_id': 'ws',
        'user_id': 7,
        'item_name': 'Testartikel',
        'category': '📦 Sonstiges',
        'expiration_date': null,
        'amount': amount,
        'price_per_unit': pricePerUnit,
        'icon': '📦',
        'unit': 'Stk',
        'source': 'manual',
        'storage_location': 'pantry',
        'is_meal_prep': false,
        'owner_id': null,
        'owner_name': null,
        'visibility_tag': 'household',
        'price_per_unit_known': priceKnown,
        'storage_location_known': priceKnown,
        'meal_prep_status_known': priceKnown,
      });

  test('(11) an empty inventory -> exact 0, complete', () {
    final summary = InventoryValueSummary.fromItems(const []);

    expect(summary.confirmedValue, 0.0);
    expect(summary.complete, isTrue);
    expect(summary.knowledge, InventoryValueKnowledge.complete);
  });

  test('(12) every item known -> exact sum, complete', () {
    final items = [
      item(priceKnown: true, pricePerUnit: 1.5, amount: 2.0), // 3.0
      item(priceKnown: true, pricePerUnit: 4.0, amount: 1.0), // 4.0
    ];
    final summary = InventoryValueSummary.fromItems(items);

    expect(summary.confirmedValue, 7.0);
    expect(summary.complete, isTrue);
    expect(summary.unknownItemCount, 0);
    expect(summary.legacyItemCount, 0);
  });

  test('(13) one unknown item -> confirmed subtotal only, incomplete/unknown',
      () {
    final items = [
      item(priceKnown: true, pricePerUnit: 2.0, amount: 1.0), // 2.0
      item(priceKnown: false, pricePerUnit: 0.0, amount: 5.0), // excluded
    ];
    final summary = InventoryValueSummary.fromItems(items);

    expect(summary.confirmedValue, 2.0);
    expect(summary.complete, isFalse);
    expect(summary.unknownItemCount, 1);
    expect(summary.legacyItemCount, 0);
    expect(summary.knowledge, InventoryValueKnowledge.unknown);
  });

  test('(14) one legacy item and no unknown -> confirmed subtotal, '
      'incomplete/legacy', () {
    final items = [
      item(priceKnown: true, pricePerUnit: 2.0, amount: 1.0), // 2.0
      item(priceKnown: null, pricePerUnit: 9.99, amount: 1.0), // excluded
    ];
    final summary = InventoryValueSummary.fromItems(items);

    expect(summary.confirmedValue, 2.0);
    expect(summary.complete, isFalse);
    expect(summary.unknownItemCount, 0);
    expect(summary.legacyItemCount, 1);
    expect(summary.knowledge, InventoryValueKnowledge.legacy);
  });

  test('(15) both unknown and legacy present -> unknown is the dominant '
      'aggregate state', () {
    final items = [
      item(priceKnown: true, pricePerUnit: 2.0, amount: 1.0),
      item(priceKnown: false, pricePerUnit: 0.0, amount: 1.0),
      item(priceKnown: null, pricePerUnit: 9.99, amount: 1.0),
    ];
    final summary = InventoryValueSummary.fromItems(items);

    expect(summary.confirmedValue, 2.0);
    expect(summary.unknownItemCount, 1);
    expect(summary.legacyItemCount, 1);
    expect(summary.complete, isFalse);
    expect(summary.knowledge, InventoryValueKnowledge.unknown);
  });
}

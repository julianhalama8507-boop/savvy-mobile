import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/widgets/inventory_price_label.dart';

/// SPEC-022A.3 mandatory scenario 36 — the shared display-value label used
/// by InventoryTile and InventoryGridCard must never render an unknown or
/// unconfirmed price as a factual "0,00 €".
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

  test('a known price renders the exact euro value', () {
    final label =
        inventoryValueLabel(item(priceKnown: true, pricePerUnit: 1.5, amount: 2.0));
    expect(label, '3.00 €');
  });

  test('a known factual zero price renders as a real 0.00 €, not omitted',
      () {
    final label = inventoryValueLabel(item(priceKnown: true, pricePerUnit: 0.0));
    expect(label, '0.00 €');
  });

  test('(36) an unknown price never renders "0,00 €" -- shows "Preis '
      'unbekannt" instead', () {
    final label =
        inventoryValueLabel(item(priceKnown: false, pricePerUnit: 0.0));
    expect(label, isNot(contains('0,00')));
    expect(label, isNot(contains('0.00')));
    expect(label, 'Preis unbekannt');
  });

  test('a legacy price never renders as confirmed truth -- shows "Preis '
      'nicht bestätigt"', () {
    final label =
        inventoryValueLabel(item(priceKnown: null, pricePerUnit: 2.49));
    expect(label, isNot(contains('2.49')));
    expect(label, 'Preis nicht bestätigt');
  });
}

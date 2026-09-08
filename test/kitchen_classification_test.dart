import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';

/// SPEC-022A.3 mandatory scenarios 31-33 — Kitchen classification must
/// never treat an explicitly UNKNOWN storage/meal-prep compatibility value
/// as a confirmed fact, while a LEGACY row keeps its pre-existing grouping
/// (no destructive UX regression for pre-migration inventory).
void main() {
  InventoryItem item({
    required String id,
    Object? storageKnown,
    StorageLocation location = StorageLocation.fridge,
    Object? mealPrepKnown,
    bool isMealPrep = false,
  }) =>
      InventoryItem.fromJson({
        'id': id.hashCode,
        'workspace_id': 'ws',
        'user_id': 7,
        'item_name': id,
        'category': '📦 Sonstiges',
        'expiration_date': null,
        'amount': 1.0,
        'price_per_unit': 1.0,
        'icon': '📦',
        'unit': 'Stk',
        'source': 'manual',
        'storage_location': location.apiValue,
        'is_meal_prep': isMealPrep,
        'owner_id': null,
        'owner_name': null,
        'visibility_tag': 'household',
        'price_per_unit_known': true,
        'storage_location_known': storageKnown,
        'meal_prep_status_known': mealPrepKnown,
      });

  test('(32) a known fridge item goes to fridgeItems', () {
    final fridgeItem = item(
        id: 'Milch', storageKnown: true, location: StorageLocation.fridge);
    final data = KitchenData(items: [fridgeItem], radar: const []);

    expect(data.fridgeItems, [fridgeItem]);
    expect(data.pantryItems, isEmpty);
    expect(data.openStorageItems, isEmpty);
  });

  test('(31) an explicitly unknown storage item is NOT classified into '
      'fridge/pantry from its compatibility raw value -- it lands in '
      'openStorageItems instead, never hidden', () {
    final unknownItem = item(
        id: 'Mystery', storageKnown: false, location: StorageLocation.fridge);
    final data = KitchenData(items: [unknownItem], radar: const []);

    expect(data.fridgeItems, isEmpty);
    expect(data.pantryItems, isEmpty);
    expect(data.openStorageItems, [unknownItem]);
    // Never hidden: it is still present in the raw items list.
    expect(data.items, contains(unknownItem));
  });

  test('a legacy storage item keeps the pre-existing compatibility grouping',
      () {
    final legacyItem = item(
        id: 'Alt', storageKnown: null, location: StorageLocation.pantry);
    final data = KitchenData(items: [legacyItem], radar: const []);

    expect(data.pantryItems, [legacyItem]);
    expect(data.openStorageItems, isEmpty);
  });

  test('(33) an explicit unknown meal-prep false compatibility value is NOT '
      'treated as a confirmed meal-prep fact -- it remains an ordinary '
      'visible item, not pinned and not hidden', () {
    final unknownMealPrep = item(
      id: 'Reste',
      storageKnown: true,
      location: StorageLocation.fridge,
      mealPrepKnown: false,
      isMealPrep: false,
    );
    final data = KitchenData(items: [unknownMealPrep], radar: const []);

    expect(data.preparedMeals, isEmpty);
    expect(data.fridgeItems, [unknownMealPrep]);
  });

  test('only a known true meal-prep status is pinned into preparedMeals', () {
    final confirmed = item(
      id: 'Vorgekocht',
      storageKnown: true,
      mealPrepKnown: true,
      isMealPrep: true,
    );
    final unknownTrue = item(
      id: 'UnbestätigtGekocht',
      storageKnown: true,
      mealPrepKnown: false,
      isMealPrep: true,
    );
    final data = KitchenData(items: [confirmed, unknownTrue], radar: const []);

    expect(data.preparedMeals, [confirmed]);
    // The unknown-true item is never silently dropped -- it flows into the
    // ordinary classification instead.
    expect(data.fridgeItems, contains(unknownTrue));
  });
}

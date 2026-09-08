import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';
import 'package:savvy/features/kitchen/models/inventory_edit_draft.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

/// SPEC-022A.3 — the PATCH-safety core of the Mobile Truth Integration
/// Gate. Mandatory scenarios 20-30 and 35: a field the user never actually
/// touched/confirmed must never appear in the PATCH body, so it can never
/// accidentally flip an UNKNOWN/LEGACY backend marker to `known`.
void main() {
  InventoryItem itemWith({
    required Object? priceKnown,
    required Object? storageKnown,
    required Object? mealPrepKnown,
    double pricePerUnit = 0.0,
    StorageLocation location = StorageLocation.fridge,
    bool isMealPrep = false,
  }) =>
      InventoryItem.fromJson({
        'id': 1,
        'workspace_id': 'ws',
        'user_id': 7,
        'item_name': 'Milch',
        'category': '🥛 Kühlregal',
        'expiration_date': null,
        'amount': 2.0,
        'price_per_unit': pricePerUnit,
        'icon': '🥛',
        'unit': 'L',
        'source': 'manual',
        'storage_location': location.apiValue,
        'is_meal_prep': isMealPrep,
        'owner_id': null,
        'owner_name': null,
        'visibility_tag': 'household',
        'price_per_unit_known': priceKnown,
        'storage_location_known': storageKnown,
        'meal_prep_status_known': mealPrepKnown,
      });

  /// A name-only edit: exactly what the mandatory DoD scenario describes
  /// -- the user opens the sheet and changes only the item name, touching
  /// none of price/storage/meal-prep (the edit sheet starts these fields
  /// empty/unselected for anything not already known -- see
  /// item_edit_sheet.dart).
  Map<String, dynamic> nameOnlyPatch(InventoryItem item) =>
      InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: 'Frischmilch',
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '',
        selectedLocation: null,
        selectedMealPrep: null,
      ).toRequestJson();

  group('(20)-(21) untouched epistemic fields are never sent', () {
    test('(20) unknown all three + name-only edit: PATCH omits '
        'price/storage/meal-prep', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final json = nameOnlyPatch(item);

      expect(json['item_name'], 'Frischmilch');
      expect(json.containsKey('price_per_unit'), isFalse);
      expect(json.containsKey('storage_location'), isFalse);
      expect(json.containsKey('is_meal_prep'), isFalse);
    });

    test('(21) legacy all three + name-only edit: same', () {
      final item = itemWith(
          priceKnown: null, storageKnown: null, mealPrepKnown: null);
      final json = nameOnlyPatch(item);

      expect(json.containsKey('price_per_unit'), isFalse);
      expect(json.containsKey('storage_location'), isFalse);
      expect(json.containsKey('is_meal_prep'), isFalse);
    });

    test('(30) an unrelated edit does not alter any knowledge state -- '
        'the source item itself is never mutated by building a draft', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      nameOnlyPatch(item);

      expect(item.priceKnowledge, FactKnowledge.unknown);
      expect(item.storageKnowledge, FactKnowledge.unknown);
      expect(item.mealPrepKnowledge, FactKnowledge.unknown);
    });
  });

  group('(22)-(23) unknown price', () {
    test('(22) unknown price + user enters 0: PATCH includes '
        'price_per_unit: 0', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '0',
        selectedLocation: null,
        selectedMealPrep: null,
      );

      expect(draft.pricePerUnit, 0.0);
      expect(draft.toRequestJson()['price_per_unit'], 0.0);
    });

    test('(23) unknown price + user enters a positive value: included', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '2,49',
        selectedLocation: null,
        selectedMealPrep: null,
      );

      expect(draft.pricePerUnit, 2.49);
      expect(draft.toRequestJson()['price_per_unit'], 2.49);
    });
  });

  group('(24)-(25) unknown storage', () {
    test('(24) unknown storage + untouched: omitted', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final json = nameOnlyPatch(item);

      expect(json.containsKey('storage_location'), isFalse);
    });

    test('(25) unknown storage + selects freezer: included', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '',
        selectedLocation: StorageLocation.freezer,
        selectedMealPrep: null,
      );

      expect(draft.location, StorageLocation.freezer);
      expect(draft.toRequestJson()['storage_location'], 'freezer');
    });
  });

  group('(26)-(28) unknown meal prep -- tri-state', () {
    test('(26) unknown meal prep + untouched: omitted', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final json = nameOnlyPatch(item);

      expect(json.containsKey('is_meal_prep'), isFalse);
    });

    test('(27) unknown meal prep + explicitly false: includes false -- '
        'never confused with "untouched"', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '',
        selectedLocation: null,
        selectedMealPrep: false,
      );

      expect(draft.isPreparedMeal, false);
      final json = draft.toRequestJson();
      expect(json.containsKey('is_meal_prep'), isTrue);
      expect(json['is_meal_prep'], false);
    });

    test('(28) unknown meal prep + explicitly true: includes true', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '',
        selectedLocation: null,
        selectedMealPrep: true,
      );

      expect(draft.toRequestJson()['is_meal_prep'], true);
    });
  });

  group('(29) known values unchanged are not redundantly sent', () {
    test('a known price/storage/meal-prep left exactly as-is is omitted', () {
      final item = itemWith(
        priceKnown: true,
        storageKnown: true,
        mealPrepKnown: true,
        pricePerUnit: 1.99,
        location: StorageLocation.pantry,
        isMealPrep: true,
      );
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        // The edit sheet prefills a known price/storage/meal-prep with the
        // real confirmed values -- an untouched save reproduces exactly
        // those.
        enteredPriceText: '1.99',
        selectedLocation: StorageLocation.pantry,
        selectedMealPrep: true,
      );

      final json = draft.toRequestJson();
      expect(json.containsKey('price_per_unit'), isFalse);
      expect(json.containsKey('storage_location'), isFalse);
      expect(json.containsKey('is_meal_prep'), isFalse);
    });

    test('a known value that IS actually changed is sent', () {
      final item = itemWith(
        priceKnown: true,
        storageKnown: true,
        mealPrepKnown: true,
        pricePerUnit: 1.99,
        location: StorageLocation.pantry,
        isMealPrep: true,
      );
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '2.49',
        selectedLocation: StorageLocation.freezer,
        selectedMealPrep: false,
      );

      final json = draft.toRequestJson();
      expect(json['price_per_unit'], 2.49);
      expect(json['storage_location'], 'freezer');
      expect(json['is_meal_prep'], false);
    });

    test('explicit 0 for a currently-known positive price is still a real '
        'change and is sent', () {
      final item = itemWith(
        priceKnown: true,
        storageKnown: false,
        mealPrepKnown: false,
        pricePerUnit: 1.99,
      );
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '0',
        selectedLocation: null,
        selectedMealPrep: null,
      );

      expect(draft.toRequestJson()['price_per_unit'], 0.0);
    });
  });

  group('(35) legacy fields behave exactly like unknown for PATCH purposes',
      () {
    test('a legacy price/storage/meal-prep left untouched is omitted', () {
      final item = itemWith(
        priceKnown: null,
        storageKnown: null,
        mealPrepKnown: null,
        pricePerUnit: 3.5,
        location: StorageLocation.fridge,
        isMealPrep: true,
      );
      final json = nameOnlyPatch(item);

      expect(json.containsKey('price_per_unit'), isFalse);
      expect(json.containsKey('storage_location'), isFalse);
      expect(json.containsKey('is_meal_prep'), isFalse);
      // The item's own knowledge state is unaffected by building the draft.
      expect(item.priceKnowledge, FactKnowledge.legacy);
      expect(item.storageKnowledge, FactKnowledge.legacy);
      expect(item.mealPrepKnowledge, FactKnowledge.legacy);
    });

    test('an explicit confirmation on a legacy field is sent like any other',
        () {
      final item = itemWith(
          priceKnown: null, storageKnown: null, mealPrepKnown: null);
      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: item.expirationDate,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '1.10',
        selectedLocation: StorageLocation.pantry,
        selectedMealPrep: true,
      );

      final json = draft.toRequestJson();
      expect(json['price_per_unit'], 1.10);
      expect(json['storage_location'], 'pantry');
      expect(json['is_meal_prep'], true);
    });
  });

  group('always-sent, non-epistemic fields are unaffected', () {
    test('item_name/amount/unit/ownership are always present, matching the '
        'pre-existing PATCH contract', () {
      final item = itemWith(
          priceKnown: false, storageKnown: false, mealPrepKnown: false);
      final json = nameOnlyPatch(item);

      expect(json['item_name'], 'Frischmilch');
      expect(json['category'], item.category);
      expect(json['amount'], item.amount);
      expect(json['unit'], item.unit);
      expect(json.containsKey('household_owned'), isTrue);
      expect(json.containsKey('visibility_tag'), isTrue);
    });
  });
}

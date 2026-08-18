import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

/// SPEC-011E: model-layer parsing tests for the repaired Kitchen/Inventory
/// contract. These payload shapes are exactly what
/// `savvy/domain/inventory/router.py` now returns (verified against a real
/// Postgres-backed FastAPI test run — see the backend `tests/test_inventory.py`
/// suite) — nothing here is speculative.
void main() {
  group('InventoryItem.fromJson', () {
    test('parses a full InventoryItemOut payload', () {
      final item = InventoryItem.fromJson({
        'id': 42,
        'workspace_id': 'user-7-workspace',
        'user_id': 7,
        'item_name': 'Milch',
        'category': '🥛 Kühlregal',
        'expiration_date': '2026-08-25',
        'amount': 2.0,
        'price_per_unit': 1.5,
        'icon': '🥛',
        'unit': 'L',
        'source': 'manual',
        'storage_location': 'fridge',
        'is_meal_prep': false,
        'owner_id': 7,
        'owner_name': null,
        'visibility_tag': 'household',
      });

      expect(item.id, 42);
      expect(item.workspaceId, 'user-7-workspace');
      expect(item.userId, 7);
      expect(item.itemName, 'Milch');
      expect(item.amount, 2.0);
      expect(item.unit, 'L');
      expect(item.location, StorageLocation.fridge);
      expect(item.isPreparedMeal, false);
      expect(item.ownership.ownerId, 7);
      expect(item.ownership.isHouseholdOwned, false);
      expect(item.ownership.visibility, ItemVisibility.household);
    });

    test('a household-owned item parses owner_id as null', () {
      final item = InventoryItem.fromJson({
        'id': 43,
        'workspace_id': 'user-7-workspace',
        'user_id': 7,
        'item_name': 'Nudeln',
        'category': '🥫 Vorrat',
        'expiration_date': '2027-01-01',
        'amount': 1.0,
        'price_per_unit': 0.9,
        'icon': '🍝',
        'unit': 'Pkg',
        'source': 'manual',
        'storage_location': 'pantry',
        'is_meal_prep': false,
        'owner_id': null,
        'owner_name': null,
        'visibility_tag': 'household',
      });

      expect(item.ownership.isHouseholdOwned, true);
      expect(item.location, StorageLocation.pantry);
    });

    test('a private item carries its owner_name', () {
      final item = InventoryItem.fromJson({
        'id': 44,
        'workspace_id': 'user-7-workspace',
        'user_id': 7,
        'item_name': 'Geheimschokolade',
        'category': '🍫 Süßes',
        'expiration_date': '2026-12-01',
        'amount': 1.0,
        'price_per_unit': 2.5,
        'icon': '🍫',
        'unit': 'Stk',
        'source': 'manual',
        'storage_location': 'pantry',
        'is_meal_prep': false,
        'owner_id': 9,
        'owner_name': 'Alex',
        'visibility_tag': 'private',
      });

      expect(item.ownership.isPrivate, true);
      expect(item.ownership.ownerName, 'Alex');
      expect(item.ownership.label(1), 'Alex');
      expect(item.ownership.label(9), 'Ich');
    });
  });

  group('ExpiryRadarItem.fromJson', () {
    test('parses a real ExpiryRadarEntryOut row', () {
      final entry = ExpiryRadarItem.fromJson({
        'id': 42,
        'name': 'Milch',
        'days': 1,
        'amount': '2 L',
      });

      expect(entry.id, 42);
      expect(entry.name, 'Milch');
      expect(entry.days, 1);
      expect(entry.severity, ExpirySeverity.soon);
    });

    test('an already-expired item is critical', () {
      final entry = ExpiryRadarItem.fromJson({
        'id': 1,
        'name': 'Joghurt',
        'days': -2,
        'amount': '1 Stk',
      });

      expect(entry.severity, ExpirySeverity.critical);
    });
  });

  group('DiscardResult.fromJson', () {
    test('parses the discard response, including a real loss_eur figure', () {
      final result = DiscardResult.fromJson({
        'item_id': 42,
        'wasted': true,
        'loss_eur': 3.0,
      });

      expect(result.itemId, 42);
      expect(result.wasted, true);
      expect(result.lossEur, 3.0);
    });
  });
}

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

  // SPEC-011F correction round: InventoryItem.expirationDate became
  // DateTime? (Shopping transfers may truthfully have unknown expiry —
  // see `savvy/domain/shopping/service.py`'s module docstring). This
  // group proves the nullable value propagates correctly through
  // InventoryItemDraft's parsing, copyWith, and PATCH serialization
  // without ever inventing a date.
  group('nullable expiration_date (SPEC-011F correction)', () {
    Map<String, dynamic> _payload({Object? expirationDate = '2026-08-25'}) => {
          'id': 50,
          'workspace_id': 'user-7-workspace',
          'user_id': 7,
          'item_name': 'Wein',
          'category': '📦 Sonstiges',
          'expiration_date': expirationDate,
          'amount': 1.0,
          'price_per_unit': 8.0,
          'icon': '📦',
          'unit': 'L',
          'source': 'shopping',
          'storage_location': 'fridge',
          'is_meal_prep': false,
          'owner_id': 7,
          'owner_name': null,
          'visibility_tag': 'household',
        };

    test('(1) InventoryItem.fromJson parses a null expiration_date without crashing', () {
      final item = InventoryItem.fromJson(_payload(expirationDate: null));

      expect(item.expirationDate, isNull);
      expect(item.hasKnownExpiry, isFalse);
      expect(item.daysUntilExpiry, isNull);
      expect(item.isExpired, isFalse);
      expect(item.isCritical, isFalse);
    });

    test('(2) InventoryItemDraft.fromItem carries a null expiration_date through '
        'without a DateTime?->DateTime assignment error', () {
      final item = InventoryItem.fromJson(_payload(expirationDate: null));
      final draft = InventoryItemDraft.fromItem(item);

      expect(draft.expirationDate, isNull);
    });

    test('(3) a known expiry is preserved through fromItem', () {
      final item = InventoryItem.fromJson(_payload());
      final draft = InventoryItemDraft.fromItem(item);

      expect(draft.expirationDate, DateTime(2026, 8, 25));
    });

    test('(4) toRequestJson omits expiration_date entirely when unknown -- '
        'never sends a fabricated date', () {
      final item = InventoryItem.fromJson(_payload(expirationDate: null));
      final draft = InventoryItemDraft.fromItem(item);

      final json = draft.toRequestJson();

      expect(json.containsKey('expiration_date'), isFalse);
    });

    test('(4b) toRequestJson includes the real date when known', () {
      final item = InventoryItem.fromJson(_payload());
      final draft = InventoryItemDraft.fromItem(item);

      final json = draft.toRequestJson();

      expect(json['expiration_date'], '2026-08-25');
    });

    test('(5) editing an unknown-expiry item without touching the date keeps '
        'it null -- no fake date is required to save other fields', () {
      final item = InventoryItem.fromJson(_payload(expirationDate: null));
      final draft = InventoryItemDraft.fromItem(item);

      // Mirrors _ItemEditSheetState._submit(): edits other fields, never
      // passes expirationDate at all.
      final edited = draft.copyWith(itemName: 'Wein (Rotwein)', amount: 2.0);

      expect(edited.expirationDate, isNull);
      expect(edited.toRequestJson().containsKey('expiration_date'), isFalse);
    });

    test('(6a) copyWith with a new date sets it', () {
      const draft = InventoryItemDraft(
        itemName: 'Wein',
        category: '📦 Sonstiges',
        expirationDate: null,
        amount: 1.0,
        unit: 'L',
        pricePerUnit: 8.0,
        location: StorageLocation.fridge,
        isPreparedMeal: false,
        ownership: ItemOwnership(),
      );

      final picked = DateTime(2026, 9, 1);
      final updated = draft.copyWith(expirationDate: picked);

      expect(updated.expirationDate, picked);
    });

    test('(6b) copyWith with no expirationDate argument leaves an existing '
        'date unchanged -- not silently cleared', () {
      final existing = DateTime(2026, 9, 1);
      final draft = InventoryItemDraft(
        itemName: 'Wein',
        category: '📦 Sonstiges',
        expirationDate: existing,
        amount: 1.0,
        unit: 'L',
        pricePerUnit: 8.0,
        location: StorageLocation.fridge,
        isPreparedMeal: false,
        ownership: const ItemOwnership(),
      );

      final updated = draft.copyWith(itemName: 'Wein (Rotwein)');

      expect(updated.expirationDate, existing);
    });

    test('(6c) copyWith(clearExpirationDate: true) explicitly clears a known '
        'date -- the sentinel flag, not a bare null argument, drives this', () {
      final draft = InventoryItemDraft(
        itemName: 'Wein',
        category: '📦 Sonstiges',
        expirationDate: DateTime(2026, 9, 1),
        amount: 1.0,
        unit: 'L',
        pricePerUnit: 8.0,
        location: StorageLocation.fridge,
        isPreparedMeal: false,
        ownership: const ItemOwnership(),
      );

      final cleared = draft.copyWith(clearExpirationDate: true);

      expect(cleared.expirationDate, isNull);
    });
  });
}

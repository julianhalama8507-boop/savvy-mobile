import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/kitchen/models/inventory_edit_draft.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

/// SPEC-011E: model-layer parsing tests for the repaired Kitchen/Inventory
/// contract. These payload shapes are exactly what
/// `savvy/domain/inventory/router.py` now returns (verified against a real
/// Postgres-backed FastAPI test run — see the backend `tests/test_inventory.py`
/// suite) — nothing here is speculative.
void main() {
  group('InventoryItem.fromJson', () {
    test('parses a full InventoryItemOut payload, including SPEC-022A.3 '
        'truth markers', () {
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
        'price_per_unit_known': true,
        'storage_location_known': true,
        'meal_prep_status_known': true,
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
      expect(item.priceKnowledge, FactKnowledge.known);
      expect(item.storageKnowledge, FactKnowledge.known);
      expect(item.mealPrepKnowledge, FactKnowledge.known);
      expect(item.confirmedPricePerUnit, 1.5);
      expect(item.confirmedTotalValue, 3.0);
      expect(item.confirmedLocation, StorageLocation.fridge);
      expect(item.confirmedMealPrepStatus, false);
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

  // SPEC-022A.3 — epistemic truth markers on InventoryItem. Mandatory
  // scenarios 7-10, 34: known/unknown/legacy price behaves distinctly, a
  // malformed storage enum fails closed, and a legacy row's ambiguity is
  // preserved through parsing rather than silently resolved.
  group('InventoryItem — epistemic truth (SPEC-022A.3)', () {
    Map<String, dynamic> payload({
      Object? pricePerUnit = 1.5,
      Object? priceKnown,
      Object? storageLocation = 'fridge',
      Object? storageKnown,
      Object? isMealPrep = false,
      Object? mealPrepKnown,
    }) => {
      'id': 60,
      'workspace_id': 'ws',
      'user_id': 7,
      'item_name': 'Testartikel',
      'category': '📦 Sonstiges',
      'expiration_date': null,
      'amount': 2.0,
      'price_per_unit': pricePerUnit,
      'icon': '📦',
      'unit': 'Stk',
      'source': 'manual',
      'storage_location': storageLocation,
      'is_meal_prep': isMealPrep,
      'owner_id': null,
      'owner_name': null,
      'visibility_tag': 'household',
      'price_per_unit_known': priceKnown,
      'storage_location_known': storageKnown,
      'meal_prep_status_known': mealPrepKnown,
    };

    test('(7) a known positive price -> confirmedPricePerUnit exact', () {
      final item = InventoryItem.fromJson(
          payload(pricePerUnit: 1.5, priceKnown: true));
      expect(item.priceKnowledge, FactKnowledge.known);
      expect(item.confirmedPricePerUnit, 1.5);
      expect(item.confirmedTotalValue, 3.0);
    });

    test('(8) a known factual zero price -> confirmed zero, not null', () {
      final item =
          InventoryItem.fromJson(payload(pricePerUnit: 0, priceKnown: true));
      expect(item.confirmedPricePerUnit, 0.0);
      expect(item.confirmedTotalValue, 0.0);
    });

    test('(9) an unknown compatibility zero price -> confirmedPricePerUnit '
        'null, never a fabricated 0.0', () {
      final item =
          InventoryItem.fromJson(payload(pricePerUnit: 0, priceKnown: false));
      expect(item.priceKnowledge, FactKnowledge.unknown);
      expect(item.confirmedPricePerUnit, isNull);
      expect(item.confirmedTotalValue, isNull);
      // The raw compatibility value is still there for wire purposes --
      // just never surfaced through the confirmed getters.
      expect(item.pricePerUnit, 0.0);
    });

    test('(10) a legacy positive compatibility price -> confirmedPricePerUnit '
        'null, never presented as confirmed truth', () {
      final item = InventoryItem.fromJson(
          payload(pricePerUnit: 2.49, priceKnown: null));
      expect(item.priceKnowledge, FactKnowledge.legacy);
      expect(item.confirmedPricePerUnit, isNull);
      expect(item.confirmedTotalValue, isNull);
      expect(item.pricePerUnit, 2.49);
    });

    test('storage/meal-prep knowledge round-trip the same true/false/null '
        'contract as price', () {
      final known = InventoryItem.fromJson(
          payload(storageKnown: true, mealPrepKnown: true));
      expect(known.storageKnowledge, FactKnowledge.known);
      expect(known.confirmedLocation, StorageLocation.fridge);
      expect(known.mealPrepKnowledge, FactKnowledge.known);
      expect(known.confirmedMealPrepStatus, false);

      final unknown = InventoryItem.fromJson(
          payload(storageKnown: false, mealPrepKnown: false));
      expect(unknown.storageKnowledge, FactKnowledge.unknown);
      expect(unknown.confirmedLocation, isNull);
      expect(unknown.mealPrepKnowledge, FactKnowledge.unknown);
      expect(unknown.confirmedMealPrepStatus, isNull);

      final legacy = InventoryItem.fromJson(payload());
      expect(legacy.storageKnowledge, FactKnowledge.legacy);
      expect(legacy.confirmedLocation, isNull);
      expect(legacy.mealPrepKnowledge, FactKnowledge.legacy);
      expect(legacy.confirmedMealPrepStatus, isNull);
    });

    test('(6) an unsupported non-null storage_location value fails parsing '
        'closed -- never silently becomes pantry/fridge/freezer', () {
      expect(
        () => InventoryItem.fromJson(payload(storageLocation: 'garage')),
        throwsFormatException,
      );
    });

    test('(34) a legacy row remains legacy after parse -- knowledge is never '
        'guessed from missing markers', () {
      final item = InventoryItem.fromJson(payload());
      expect(item.priceKnowledge, FactKnowledge.legacy);
      expect(item.storageKnowledge, FactKnowledge.legacy);
      expect(item.mealPrepKnowledge, FactKnowledge.legacy);
    });

    test('a malformed (non-bool/non-null) truth marker fails parsing, never '
        'silently treated as legacy', () {
      expect(
        () => InventoryItem.fromJson(payload(priceKnown: 'yes')),
        throwsFormatException,
      );
    });

    // SPEC-022A.3 correction pass — toJson() previously omitted the three
    // truth markers entirely, so a JSON round-trip silently degraded a
    // genuinely KNOWN or UNKNOWN item to LEGACY (a missing key parses as
    // legacy) instead of preserving it.
    group('InventoryItem.toJson -> fromJson round-trip preserves knowledge',
        () {
      for (final knowledge in FactKnowledge.values) {
        test('$knowledge survives the round-trip for all three markers', () {
          final priceMarker = switch (knowledge) {
            FactKnowledge.known => true,
            FactKnowledge.unknown => false,
            FactKnowledge.legacy => null,
          };
          final original = InventoryItem.fromJson(payload(
            priceKnown: priceMarker,
            storageKnown: priceMarker,
            mealPrepKnown: priceMarker,
          ));

          final roundTripped = InventoryItem.fromJson(original.toJson());

          expect(roundTripped.priceKnowledge, knowledge);
          expect(roundTripped.storageKnowledge, knowledge);
          expect(roundTripped.mealPrepKnowledge, knowledge);
        });
      }

      test('toJson emits the exact backend wire values for each state', () {
        final known = InventoryItem.fromJson(payload(
            priceKnown: true, storageKnown: true, mealPrepKnown: true));
        expect(known.toJson()['price_per_unit_known'], true);
        expect(known.toJson()['storage_location_known'], true);
        expect(known.toJson()['meal_prep_status_known'], true);

        final unknown = InventoryItem.fromJson(payload(
            priceKnown: false, storageKnown: false, mealPrepKnown: false));
        expect(unknown.toJson()['price_per_unit_known'], false);
        expect(unknown.toJson()['storage_location_known'], false);
        expect(unknown.toJson()['meal_prep_status_known'], false);

        final legacy = InventoryItem.fromJson(payload());
        expect(legacy.toJson()['price_per_unit_known'], isNull);
        expect(legacy.toJson()['storage_location_known'], isNull);
        expect(legacy.toJson()['meal_prep_status_known'], isNull);
        // Explicitly present as a null value, not simply absent -- fromJson
        // treats a missing key and an explicit null identically, but this
        // still proves toJson is deliberately emitting the key.
        expect(legacy.toJson().containsKey('price_per_unit_known'), isTrue);
      });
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
      // No loss_eur_known key in this payload -> legacy, never guessed.
      expect(result.lossKnowledge, FactKnowledge.legacy);
      expect(result.confirmedLossEur, isNull);
    });

    // SPEC-022A.3 mandatory scenarios 16-19.
    test('(16) a known loss -> confirmedLossEur exact', () {
      final result = DiscardResult.fromJson({
        'item_id': 1,
        'wasted': true,
        'loss_eur': 3.4,
        'loss_eur_known': true,
      });
      expect(result.lossKnowledge, FactKnowledge.known);
      expect(result.confirmedLossEur, 3.4);
    });

    test('(17) a factual known zero loss -> confirmed zero, not null', () {
      final result = DiscardResult.fromJson({
        'item_id': 2,
        'wasted': false,
        'loss_eur': 0.0,
        'loss_eur_known': true,
      });
      expect(result.confirmedLossEur, 0.0);
    });

    test('(18) an unknown loss -> confirmedLossEur null, never a fabricated '
        '0.00', () {
      final result = DiscardResult.fromJson({
        'item_id': 3,
        'wasted': true,
        'loss_eur': 0.0,
        'loss_eur_known': false,
      });
      expect(result.lossKnowledge, FactKnowledge.unknown);
      expect(result.confirmedLossEur, isNull);
    });

    test('(19) a legacy loss -> confirmedLossEur null', () {
      final result = DiscardResult.fromJson({
        'item_id': 4,
        'wasted': true,
        'loss_eur': 5.0,
        'loss_eur_known': null,
      });
      expect(result.lossKnowledge, FactKnowledge.legacy);
      expect(result.confirmedLossEur, isNull);
    });

    test('a malformed loss_eur_known marker fails parsing closed', () {
      expect(
        () => DiscardResult.fromJson({
          'item_id': 5,
          'wasted': true,
          'loss_eur': 1.0,
          'loss_eur_known': 'true',
        }),
        throwsFormatException,
      );
    });
  });

  // SPEC-011F correction round, carried forward into SPEC-022A.3's
  // InventoryItemEditDraft (which replaces the old InventoryItemDraft):
  // InventoryItem.expirationDate became DateTime? (Shopping transfers may
  // truthfully have unknown expiry — see
  // `savvy/domain/shopping/service.py`'s module docstring). This group
  // proves the nullable value propagates correctly through
  // InventoryItemEditDraft's construction and PATCH serialization without
  // ever inventing a date.
  //
  // Note: the old InventoryItemDraft.copyWith(clearExpirationDate: true)
  // sentinel-flag mechanism no longer exists. That flag existed only to
  // disambiguate "not provided" from "explicitly clear it" across
  // INCREMENTAL copyWith calls; InventoryItemEditDraft is instead built
  // exactly ONCE, at submit time, from the edit sheet's own local state
  // (see item_edit_sheet.dart and InventoryItemEditDraft.fromEdit), so a
  // plain `DateTime?` constructor parameter already expresses "known" vs.
  // "unknown" with no ambiguity — the sentinel is not merely renamed, it
  // is no longer needed.
  group('nullable expiration_date (SPEC-011F correction)', () {
    Map<String, dynamic> payload({Object? expirationDate = '2026-08-25'}) => {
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

    InventoryItemEditDraft draftFor(InventoryItem item, {String? itemName, double? amount}) =>
        InventoryItemEditDraft.fromEdit(
          item: item,
          itemName: itemName ?? item.itemName,
          category: item.category,
          expirationDate: item.expirationDate,
          amount: amount ?? item.amount,
          unit: item.unit,
          ownership: item.ownership,
          enteredPriceText: '',
          selectedLocation: null,
          selectedMealPrep: null,
        );

    test(
      '(1) InventoryItem.fromJson parses a null expiration_date without crashing',
      () {
        final item = InventoryItem.fromJson(payload(expirationDate: null));

        expect(item.expirationDate, isNull);
        expect(item.hasKnownExpiry, isFalse);
        expect(item.daysUntilExpiry, isNull);
        expect(item.isExpired, isFalse);
        expect(item.isCritical, isFalse);
      },
    );

    test(
      '(2) InventoryItemEditDraft.fromEdit carries a null expiration_date '
      'through without a DateTime?->DateTime assignment error',
      () {
        final item = InventoryItem.fromJson(payload(expirationDate: null));
        final draft = draftFor(item);

        expect(draft.expirationDate, isNull);
      },
    );

    test('(3) a known expiry is preserved through fromEdit', () {
      final item = InventoryItem.fromJson(payload());
      final draft = draftFor(item);

      expect(draft.expirationDate, DateTime(2026, 8, 25));
    });

    test('(4) toRequestJson omits expiration_date entirely when unknown -- '
        'never sends a fabricated date', () {
      final item = InventoryItem.fromJson(payload(expirationDate: null));
      final draft = draftFor(item);

      final json = draft.toRequestJson();

      expect(json.containsKey('expiration_date'), isFalse);
    });

    test('(4b) toRequestJson includes the real date when known', () {
      final item = InventoryItem.fromJson(payload());
      final draft = draftFor(item);

      final json = draft.toRequestJson();

      expect(json['expiration_date'], '2026-08-25');
    });

    test('(5) editing an unknown-expiry item without touching the date keeps '
        'it null -- no fake date is required to save other fields', () {
      final item = InventoryItem.fromJson(payload(expirationDate: null));

      // Mirrors _ItemEditSheetState._submit(): edits other fields, the
      // expiration date passed through is still exactly item.expirationDate
      // (the sheet never invents one).
      final edited = draftFor(item, itemName: 'Wein (Rotwein)', amount: 2.0);

      expect(edited.expirationDate, isNull);
      expect(edited.toRequestJson().containsKey('expiration_date'), isFalse);
    });

    test('a freshly-picked date is stored and serialized faithfully', () {
      final item = InventoryItem.fromJson(payload(expirationDate: null));
      final picked = DateTime(2026, 9, 1);

      final draft = InventoryItemEditDraft.fromEdit(
        item: item,
        itemName: item.itemName,
        category: item.category,
        expirationDate: picked,
        amount: item.amount,
        unit: item.unit,
        ownership: item.ownership,
        enteredPriceText: '',
        selectedLocation: null,
        selectedMealPrep: null,
      );

      expect(draft.expirationDate, picked);
      expect(draft.toRequestJson()['expiration_date'], '2026-09-01');
    });
  });
}

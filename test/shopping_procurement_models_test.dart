import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';

/// SPEC-013: model-layer parsing tests for the procurement fields added to
/// `ShoppingItemOut`/`ShoppingPlanItem`. These payload shapes mirror exactly
/// what `savvy/domain/shopping/router.py` now returns — verified against
/// the backend's real Postgres-backed test suite
/// (tests/test_shopping_procurement.py).
void main() {
  group('ShoppingItem.fromJson — procurement fields', () {
    Map<String, dynamic> baseJson({Map<String, dynamic>? overrides}) => {
          'id': 1,
          'workspace_id': 'user-1-workspace',
          'user_id': 1,
          'item_name': 'Nudeln',
          'category': '🍞 Vorrat',
          'amount': 1000.0,
          'unit': 'g',
          'est_price': 2.5,
          'reason': 'Rezept: Bolognese',
          'price_per_unit': 0.0025,
          'checked': false,
          'owner_id': null,
          'owner_name': null,
          'visibility_tag': 'household',
          'required_amount': 750.0,
          'package_size': 500.0,
          'package_unit': 'g',
          'packages_to_buy': 2,
          'procurement_mode': 'automatic',
          ...?overrides,
        };

    test('parses a known-package automatic row', () {
      final item = ShoppingItem.fromJson(baseJson());

      expect(item.amount, 1000.0);
      expect(item.requiredAmount, 750.0);
      expect(item.packageSize, 500.0);
      expect(item.packageUnit, 'g');
      expect(item.packagesToBuy, 2);
      expect(item.procurementMode, ProcurementMode.automatic);
      expect(item.hasKnownPackage, true);
    });

    test('parses an override row', () {
      final item = ShoppingItem.fromJson(
        baseJson(overrides: {'procurement_mode': 'override', 'amount': 750.0}),
      );
      expect(item.procurementMode, ProcurementMode.override_);
      expect(item.amount, 750.0);
      expect(item.requiredAmount, 750.0);
    });

    test('unknown package size parses as null, not a guess', () {
      final item = ShoppingItem.fromJson(baseJson(overrides: {
        'package_size': null,
        'package_unit': null,
        'packages_to_buy': null,
        'amount': 750.0,
      }));
      expect(item.packageSize, isNull);
      expect(item.packagesToBuy, isNull);
      expect(item.hasKnownPackage, false);
      expect(item.amount, item.requiredAmount);
    });

    test('a plain manual row defaults procurementMode to manual', () {
      final item = ShoppingItem.fromJson({
        'id': 2,
        'workspace_id': 'user-1-workspace',
        'user_id': 1,
        'item_name': 'Kaugummi',
        'category': '📦 Sonstiges',
        'amount': 1.0,
        'unit': 'Stk',
        'est_price': 1.0,
        'reason': 'manual',
        'price_per_unit': 1.0,
        'checked': false,
        'required_amount': 1.0,
      });
      expect(item.procurementMode, ProcurementMode.manual);
      expect(item.packageSize, isNull);
    });

    test('missing required_amount falls back to amount (older payload shape)', () {
      final json = baseJson()..remove('required_amount');
      final item = ShoppingItem.fromJson(json);
      expect(item.requiredAmount, item.amount);
    });
  });

  group('ShoppingItem — SPEC-017A package surplus', () {
    Map<String, dynamic> baseJson({Map<String, dynamic>? overrides}) => {
          'id': 1,
          'workspace_id': 'user-1-workspace',
          'user_id': 1,
          'item_name': 'Nudeln',
          'category': '🍞 Vorrat',
          'amount': 500.0,
          'unit': 'g',
          'est_price': 2.5,
          'reason': 'Rezept: Bolognese',
          'price_per_unit': 0.0025,
          'checked': false,
          'required_amount': 400.0,
          'package_size': 500.0,
          'package_unit': 'g',
          'packages_to_buy': 1,
          'procurement_mode': 'automatic',
          ...?overrides,
        };

    test('positive surplus: known package, buy exceeds required', () {
      final item = ShoppingItem.fromJson(baseJson());
      expect(item.packageSurplus, 100.0);
      expect(item.hasPackageSurplus, isTrue);
    });

    test('zero surplus: buy exactly matches required (no false leftover)', () {
      final item = ShoppingItem.fromJson(
        baseJson(overrides: {'amount': 400.0, 'required_amount': 400.0}),
      );
      expect(item.packageSurplus, 0.0);
      expect(item.hasPackageSurplus, isFalse);
    });

    test('no known package: surplus is always 0, never implied', () {
      final item = ShoppingItem.fromJson(baseJson(overrides: {
        'amount': 400.0,
        'required_amount': 400.0,
        'package_size': null,
        'package_unit': null,
        'packages_to_buy': null,
      }));
      expect(item.hasKnownPackage, isFalse);
      expect(item.packageSurplus, 0.0);
      expect(item.hasPackageSurplus, isFalse);
    });

    test('multi-package: surplus reflects the real leftover across packages', () {
      final item = ShoppingItem.fromJson(baseJson(overrides: {
        'amount': 1000.0,
        'required_amount': 750.0,
        'packages_to_buy': 2,
      }));
      expect(item.packageSurplus, 250.0);
      expect(item.hasPackageSurplus, isTrue);
    });
  });

  group('ShoppingPlanEntry.fromJson — procurement preview', () {
    test('shows both raw requirement and package-rounded recommendation', () {
      final entry = ShoppingPlanEntry.fromJson({
        'key': 'nudel',
        'name': 'Nudeln',
        'icon': '🍝',
        'cat': '🍞 Vorrat',
        'unit': 'g',
        'amount': 1000.0,
        'required_amount': 750.0,
        'package_size': 500.0,
        'package_unit': 'g',
        'packages_to_buy': 2,
        'est': 2.5,
        'recipes': ['Bolognese'],
        'meals': 1,
        'reason': 'Rezept: Bolognese',
        'priority': 'later',
      });

      expect(entry.amount, 1000.0);
      expect(entry.requiredAmount, 750.0);
      expect(entry.packagesToBuy, 2);
      expect(entry.hasKnownPackage, true);
    });
  });
}

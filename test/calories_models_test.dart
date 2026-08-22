import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/calories/models/food_search_models.dart';

void main() {
  group('CalorieLogEntry.fromJson', () {
    test('parses a real NutritionLogEntryOut payload', () {
      final entry = CalorieLogEntry.fromJson({
        'id': '11111111-1111-1111-1111-111111111111',
        'workspace_id': 'ws-1',
        'owner_id': 7,
        'visibility_tag': 'household',
        'description': 'Banane',
        'kcal': 105.0,
        'logged_at': '2026-08-07',
        'source': 'manual',
        'carbs_g': 27.0,
        'protein_g': 1.3,
        'fat_g': 0.4,
      });

      expect(entry.id, '11111111-1111-1111-1111-111111111111');
      expect(entry.itemName, 'Banane');
      expect(entry.calories, 105.0);
      expect(entry.date, DateTime.parse('2026-08-07'));
      expect(entry.hasMacros, isTrue);
    });

    test('a manual entry with zero macros parses cleanly and is not treated '
        'as real macro data', () {
      final entry = CalorieLogEntry.fromJson({
        'id': '22222222-2222-2222-2222-222222222222',
        'workspace_id': 'ws-1',
        'owner_id': 7,
        'visibility_tag': 'household',
        'description': 'Kaffee',
        'kcal': 5.0,
        'logged_at': '2026-08-07',
        'source': 'manual',
        'carbs_g': 0.0,
        'protein_g': 0.0,
        'fat_g': 0.0,
      });

      expect(entry.hasMacros, isFalse);
    });

    test('parses SPEC-015C catalog provenance fields when present', () {
      final entry = CalorieLogEntry.fromJson({
        'id': '33333333-3333-3333-3333-333333333333',
        'workspace_id': 'ws-1',
        'owner_id': 7,
        'visibility_tag': 'household',
        'description': 'Banana, raw',
        'kcal': 106.8,
        'logged_at': '2026-08-07',
        'source': 'food_search',
        'carbs_g': 27.4,
        'protein_g': 1.3,
        'fat_g': 0.4,
        'provider': 'usda',
        'provider_external_id': '1105073',
        'quantity_value': 120.0,
        'quantity_unit': 'g',
        'nutrition_basis_snapshot': 'per_100g',
      });

      expect(entry.provider, 'usda');
      expect(entry.providerExternalId, '1105073');
      expect(entry.quantityValue, 120.0);
      expect(entry.quantityUnit, 'g');
    });

    test('a manual entry (no provider fields in the payload) leaves '
        'provenance fields null, never fabricated', () {
      final entry = CalorieLogEntry.fromJson({
        'id': '44444444-4444-4444-4444-444444444444',
        'workspace_id': 'ws-1',
        'owner_id': 7,
        'visibility_tag': 'household',
        'description': 'Handgemacht',
        'kcal': 50.0,
        'logged_at': '2026-08-07',
        'source': 'manual',
        'carbs_g': 0.0,
        'protein_g': 0.0,
        'fat_g': 0.0,
      });

      expect(entry.provider, isNull);
      expect(entry.providerExternalId, isNull);
      expect(entry.quantityValue, isNull);
    });
  });

  group('FoodLogRequest.toJson', () {
    test('always sends description/kcal/source, matching NutritionLogEntryCreate', () {
      const request = FoodLogRequest(name: 'Apfel', kcal: 80);
      final json = request.toJson();

      expect(json['description'], 'Apfel');
      expect(json['kcal'], 80);
      expect(json['source'], 'manual');
    });

    test('sends blank macros as 0.0 — the backend columns are NOT NULL, so '
        'there is no "omitted" wire state for a macro', () {
      const request = FoodLogRequest(name: 'Apfel', kcal: 80);
      final json = request.toJson();

      expect(json['carbs_g'], 0.0);
      expect(json['protein_g'], 0.0);
      expect(json['fat_g'], 0.0);
      expect(json.containsKey('grams'), isFalse,
          reason: 'grams is client-only scratch state, never part of the wire contract');
    });

    test('carries through exactly the macros the user typed', () {
      const request = FoodLogRequest(
        name: 'Haferflocken',
        kcal: 150,
        grams: 50,
        carbsG: 27,
        proteinG: 5,
        fatG: 3,
      );
      final json = request.toJson();

      expect(json['carbs_g'], 27);
      expect(json['protein_g'], 5);
      expect(json['fat_g'], 3);
      expect(json.containsKey('grams'), isFalse);
    });
  });

  group('FoodSearchResult.fromJson / isLoggable', () {
    test('a complete per-100g result is loggable', () {
      final result = FoodSearchResult.fromJson({
        'provider': 'usda',
        'external_id': '1105073',
        'name': 'Banana, raw',
        'brand': null,
        'data_type': 'Foundation',
        'nutrition_basis': 'per_100g',
        'kcal': 89.0,
        'protein_g': 1.09,
        'carbs_g': 22.84,
        'fat_g': 0.33,
        'data_complete': true,
      });

      expect(result.isLoggable, isTrue);
    });

    test('a BLS provider result parses identically — the app never needs '
        'a provider-specific model (SPEC-015C BLS integration)', () {
      final result = FoodSearchResult.fromJson({
        'provider': 'bls',
        'external_id': 'F503100',
        'name': 'Banane roh',
        'brand': null,
        'data_type': null,
        'nutrition_basis': 'per_100g',
        'kcal': 79.0,
        'protein_g': 1.319,
        'carbs_g': 15.89,
        'fat_g': 0.4,
        'data_complete': true,
      });

      expect(result.provider, 'bls');
      expect(result.isLoggable, isTrue);
    });

    test('an incomplete result is never loggable, regardless of basis', () {
      final result = FoodSearchResult.fromJson({
        'provider': 'usda',
        'external_id': '1',
        'name': 'Mystery Food',
        'nutrition_basis': 'per_100g',
        'kcal': 100.0,
        'protein_g': null,
        'carbs_g': null,
        'fat_g': null,
        'data_complete': false,
      });

      expect(result.isLoggable, isFalse);
    });
  });

  group('LogFromFoodRequest.toJson', () {
    test('sends only provider/external_id/quantity — never a macro field', () {
      const request = LogFromFoodRequest(
        provider: 'usda',
        externalId: '1105073',
        quantityValue: 120,
      );
      final json = request.toJson();

      expect(json['provider'], 'usda');
      expect(json['external_id'], '1105073');
      expect(json['quantity'], {'value': 120, 'unit': 'g'});
      expect(json.containsKey('kcal'), isFalse);
      expect(json.containsKey('protein_g'), isFalse);
      expect(json.containsKey('carbs_g'), isFalse);
      expect(json.containsKey('fat_g'), isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/calories/models/calories_models.dart';

void main() {
  group('CalorieLogEntry.fromJson', () {
    test('parses a full backend CalorieLogOut payload', () {
      final entry = CalorieLogEntry.fromJson({
        'id': 7,
        'item_name': 'Banane',
        'calories': 105.0,
        'date': '2026-08-07',
        'grams': 120.0,
        'source': 'manual',
        'carbs_g': 27.0,
        'protein_g': 1.3,
        'fat_g': 0.4,
      });

      expect(entry.id, 7);
      expect(entry.itemName, 'Banane');
      expect(entry.calories, 105.0);
      expect(entry.date, DateTime.parse('2026-08-07'));
      expect(entry.hasMacros, isTrue);
    });

    test('a manual entry with no macros parses cleanly and is not faked', () {
      final entry = CalorieLogEntry.fromJson({
        'id': 8,
        'item_name': 'Kaffee',
        'calories': 5.0,
        'date': '2026-08-07',
        'grams': null,
        'source': 'manual',
        'carbs_g': null,
        'protein_g': null,
        'fat_g': null,
      });

      expect(entry.hasMacros, isFalse);
      expect(entry.carbsG, isNull);
      expect(entry.proteinG, isNull);
      expect(entry.fatG, isNull);
    });
  });

  group('FoodLogRequest.toJson', () {
    test('always sends name/kcal/source', () {
      const request = FoodLogRequest(name: 'Apfel', kcal: 80);
      final json = request.toJson();

      expect(json['name'], 'Apfel');
      expect(json['kcal'], 80);
      expect(json['source'], 'manual');
    });

    test('omits optional fields the user left blank, rather than sending 0', () {
      const request = FoodLogRequest(name: 'Apfel', kcal: 80);
      final json = request.toJson();

      expect(json.containsKey('grams'), isFalse);
      expect(json.containsKey('carbs_g'), isFalse);
      expect(json.containsKey('protein_g'), isFalse);
      expect(json.containsKey('fat_g'), isFalse);
    });

    test('carries through exactly the macros the user typed, never estimated ones', () {
      const request = FoodLogRequest(
        name: 'Haferflocken',
        kcal: 150,
        grams: 50,
        carbsG: 27,
        proteinG: 5,
        fatG: 3,
      );
      final json = request.toJson();

      expect(json['grams'], 50);
      expect(json['carbs_g'], 27);
      expect(json['protein_g'], 5);
      expect(json['fat_g'], 3);
    });
  });

  group('RecentLoggableProduct.fromJson', () {
    test('parses the plain-dict shape (no id/date)', () {
      final product = RecentLoggableProduct.fromJson({
        'name': 'Banane',
        'calories': 105.0,
        'grams': 120.0,
        'kcal_per_100': 87.5,
        'source': 'manual',
        'carbs_g': 27.0,
        'protein_g': 1.3,
        'fat_g': 0.4,
      });

      expect(product.name, 'Banane');
      expect(product.kcalPer100, 87.5);
    });
  });
}

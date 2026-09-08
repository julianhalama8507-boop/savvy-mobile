import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

/// SPEC-022A.3 correction pass — `InventoryRepository.addItem`'s wire
/// contract. The backend derives `storage_location_known`/
/// `meal_prep_status_known` from whether the POST body actually contains
/// `storage_location`/`is_meal_prep` at all (Pydantic v2
/// `model_fields_set`), so a compatibility default sent for a fact the
/// caller never actually asked the user to confirm would falsely mark it
/// KNOWN. These tests capture the real request body `addItem` sends,
/// mirroring the wire-contract test pattern already used for
/// `runKitchenAudit` in kitchen_audit_test.dart.
void main() {
  ({InventoryRepository repo, Map<String, dynamic> Function() body})
      captureRepo() {
    Map<String, dynamic>? captured;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      captured = (options.data as Map).cast<String, dynamic>();
      handler.resolve(Response(
        requestOptions: options,
        statusCode: 201,
        data: {
          'id': 1,
          'workspace_id': 'ws-1',
          'user_id': 1,
          'item_name': 'Milch',
          'category': 'Kühlregal',
          'expiration_date': '2026-08-25',
          'amount': 1.0,
          'price_per_unit': 1.5,
          'icon': '🥛',
          'unit': 'L',
          'source': 'manual',
          'storage_location': 'fridge',
          'is_meal_prep': false,
          'owner_id': null,
          'owner_name': null,
          'visibility_tag': 'household',
        },
      ));
    }));
    return (
      repo: InventoryRepository(ApiClient(dio: dio)),
      body: () => captured!,
    );
  }

  group('InventoryRepository.addItem — epistemic wire contract', () {
    test(
      '(1) manual Quick-Add without explicit location/meal-prep: request '
      'body omits storage_location and is_meal_prep entirely',
      () async {
        final c = captureRepo();

        await c.repo.addItem(
          'ws-1',
          itemName: 'Milch',
          category: 'Kühlregal',
          expirationDate: DateTime(2026, 8, 25),
          amount: 1.0,
          unit: 'L',
          pricePerUnit: 1.5,
        );

        final body = c.body();
        expect(body.containsKey('storage_location'), isFalse);
        expect(body.containsKey('is_meal_prep'), isFalse);
      },
    );

    test(
      '(2) addItem called WITH explicit location/meal-prep: both fields '
      'are serialized exactly',
      () async {
        final c = captureRepo();

        await c.repo.addItem(
          'ws-1',
          itemName: 'Milch',
          category: 'Kühlregal',
          expirationDate: DateTime(2026, 8, 25),
          amount: 1.0,
          unit: 'L',
          pricePerUnit: 1.5,
          location: StorageLocation.freezer,
          isMealPrep: true,
        );

        final body = c.body();
        expect(body['storage_location'], 'freezer');
        expect(body['is_meal_prep'], true);
      },
    );

    test(
      '(3) price remains sent unconditionally, matching the current '
      'Quick-Add form which explicitly collects it',
      () async {
        final c = captureRepo();

        await c.repo.addItem(
          'ws-1',
          itemName: 'Milch',
          category: 'Kühlregal',
          expirationDate: DateTime(2026, 8, 25),
          amount: 1.0,
          unit: 'L',
          pricePerUnit: 2.49,
        );

        final body = c.body();
        expect(body.containsKey('price_per_unit'), isTrue);
        expect(body['price_per_unit'], 2.49);
      },
    );

    test('a household-owned explicit-false meal-prep is still sent (false '
        'is a real confirmation, not "omitted")', () async {
      final c = captureRepo();

      await c.repo.addItem(
        'ws-1',
        itemName: 'Milch',
        category: 'Kühlregal',
        expirationDate: DateTime(2026, 8, 25),
        amount: 1.0,
        unit: 'L',
        pricePerUnit: 1.0,
        isMealPrep: false,
      );

      final body = c.body();
      expect(body.containsKey('is_meal_prep'), isTrue);
      expect(body['is_meal_prep'], false);
    });

    test('always-sent fields (name/category/amount/unit/source/ownership) '
        'are unaffected by the location/meal-prep correction', () async {
      final c = captureRepo();

      await c.repo.addItem(
        'ws-1',
        itemName: 'Milch',
        category: 'Kühlregal',
        expirationDate: DateTime(2026, 8, 25),
        amount: 2.0,
        unit: 'L',
        pricePerUnit: 1.5,
        ownership: const ItemOwnership(),
      );

      final body = c.body();
      expect(body['item_name'], 'Milch');
      expect(body['category'], 'Kühlregal');
      expect(body['amount'], 2.0);
      expect(body['unit'], 'L');
      expect(body['source'], 'manual');
      expect(body.containsKey('household_owned'), isTrue);
    });
  });
}

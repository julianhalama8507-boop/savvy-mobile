import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';

import 'support/northstar_fixtures.dart';

void main() {
  group('projection parsing', () {
    test('parses a full projection with exact allocations', () {
      final p = NorthstarShoppingProjection.fromJson(
        projectionJson(
          scope: 'household',
          total: 3.5,
          items: [
            projectionItemJson(
              pricePerUnit: 0.007,
              totalPrice: 3.5,
              household: true,
            ),
          ],
        ),
      );
      expect(p.scope, NorthstarShoppingScope.household);
      expect(p.totalEstimatedCost, 3.5);
      final item = p.items.single;
      expect(item.buyAmount, 500);
      expect(item.packagesToBuy, 1);
      expect(item.householdTag, isTrue);
      expect(item.urgency, NorthstarShoppingUrgency.today);
      expect(item.allocations.single.needId, 'need-reis:g');
      expect(item.allocations.single.ownerId, 7);
    });

    test('keeps unknown prices and package info null — never zero', () {
      final item = NorthstarProjectionItem.fromJson(
        projectionItemJson(packageSize: null, packages: null),
      );
      expect(item.estimatedPricePerUnit, isNull);
      expect(item.estimatedTotalPrice, isNull);
      expect(item.packageSize, isNull);
      expect(item.packagesToBuy, isNull);
    });

    test('a household-owned allocation has a null owner', () {
      final item = NorthstarProjectionItem.fromJson(
        projectionItemJson(
          allocations: [
            {'need_id': 'n', 'owner_id': null, 'amount': 5.0, 'unit': 'g'},
          ],
        ),
      );
      expect(item.allocations.single.ownerId, isNull);
    });

    test('null total stays null when the cost is incomplete', () {
      final p = NorthstarShoppingProjection.fromJson(
        projectionJson(items: [projectionItemJson()], complete: false),
      );
      expect(p.totalEstimatedCost, isNull);
      expect(p.estimatedCostComplete, isFalse);
    });

    test('rejects malformed payloads instead of inventing defaults', () {
      expect(
        () => NorthstarProjectionItem.fromJson(
          projectionItemJson(urgency: 'whenever'),
        ),
        throwsFormatException,
      );
      expect(
        () => NorthstarShoppingProjection.fromJson({
          ...projectionJson(),
          'scope': 'galaxy',
        }),
        throwsFormatException,
      );
      final broken = projectionItemJson()..remove('allocations');
      expect(
        () => NorthstarProjectionItem.fromJson(broken),
        throwsFormatException,
      );
      final noKey = projectionItemJson()..remove('projection_key');
      expect(
        () => NorthstarProjectionItem.fromJson(noKey),
        throwsFormatException,
      );
      expect(
        () => NorthstarShoppingProjection.fromJson('nope'),
        throwsFormatException,
      );
    });
  });

  group('finish payload', () {
    test('price_per_unit is always null, even when an estimate exists', () {
      final item = NorthstarProjectionItem.fromJson(
        projectionItemJson(pricePerUnit: 0.01, totalPrice: 5),
      );
      final json = NorthstarFinishLine.fromProjectionItem(item).toJson();
      expect(json.containsKey('price_per_unit'), isTrue);
      expect(json['price_per_unit'], isNull);
    });

    test('uses the exact buy amount, canonical unit and allocations', () {
      final item = NorthstarProjectionItem.fromJson(
        projectionItemJson(
          buy: 750,
          allocations: [
            {'need_id': 'a', 'owner_id': 1, 'amount': 500.0, 'unit': 'g'},
            {'need_id': 'b', 'owner_id': 2, 'amount': 250.0, 'unit': 'g'},
          ],
        ),
      );
      final json = NorthstarFinishLine.fromProjectionItem(item).toJson();
      expect(json['amount'], 750);
      expect(json['unit'], 'g');
      expect(json['product_key'], 'reis');
      expect(json['allocations'], [
        {'need_id': 'a', 'amount': 500.0},
        {'need_id': 'b', 'amount': 250.0},
      ]);
    });

    test('request carries only finish_key, scope and lines', () {
      final item = NorthstarProjectionItem.fromJson(projectionItemJson());
      final json =
          NorthstarFinishRequest(
            finishKey: 'k',
            scope: NorthstarShoppingScope.household,
            lines: [NorthstarFinishLine.fromProjectionItem(item)],
          ).toJson();
      expect(json.keys.toSet(), {'finish_key', 'scope', 'lines'});
      expect(json['scope'], 'household');
      final text = json.toString();
      expect(text.contains('owner_id'), isFalse);
      expect(text.contains('workspace'), isFalse);
      expect(text.contains('visibility'), isFalse);
    });

    test('parses a finish result and rejects a malformed one', () {
      final r = NorthstarFinishResult.fromJson({
        'inventory_item_ids': [1, 2],
        'fulfilments': [
          {
            'need_id': 'n',
            'amount': 5.0,
            'unit': 'g',
            'replayed': false,
            'need_status': 'fulfilled',
          },
        ],
        'replayed': true,
      });
      expect(r.replayed, isTrue);
      expect(r.inventoryItemIds, [1, 2]);
      expect(r.fulfilments.single.needStatus, 'fulfilled');
      expect(
        () => NorthstarFinishResult.fromJson({'replayed': false}),
        throwsFormatException,
      );
    });
  });
}

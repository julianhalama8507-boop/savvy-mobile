import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';

import 'support/northstar_fixtures.dart';

/// A household row that exists for a Reserve Profile (minimum stock) has NO Need
/// behind it: `allocations` is empty and the backend adds `reserve_gap_amount`.
/// The existing list must read it, never offer "Entfernen" for it, and finish it
/// as an ordinary purchase line without allocations.
Map<String, dynamic> _reserveRow() => {
  ...projectionItemJson(
    key: 'reis:g',
    name: 'Reis',
    buy: 500,
    allocations: const <Map<String, dynamic>>[],
  ),
  'household_tag': true,
  'reserve_gap_amount': 500.0,
};

void main() {
  test('a row without any Need is read as an ordinary row', () {
    final item = NorthstarProjectionItem.fromJson(_reserveRow());

    expect(item.allocations, isEmpty);
    expect(item.buyAmount, 500);
    expect(item.householdTag, isTrue);
    expect(item.foodClassification, isNull);
  });

  test('"Entfernen" is never offered for it - there is no Need to cancel', () {
    final item = NorthstarProjectionItem.fromJson(_reserveRow());

    expect(canRemoveRow(item, viewerId: 7), isFalse);
    final choices = removalChoices(item, viewerId: 7);
    expect(choices.choices, isEmpty);
  });

  test('finishing it sends a line with no allocations and no invented food flag',
      () {
    final item = NorthstarProjectionItem.fromJson(_reserveRow());

    final json =
        NorthstarFinishLine.fromProjectionItem(
          item,
          confirmedLineTotal: 1.99,
        ).toJson();

    expect(json['allocations'], isEmpty);
    expect(json['amount'], 500);
    expect(json['line_total'], '1.99');
    expect(json.containsKey('is_food'), isFalse);
  });
}

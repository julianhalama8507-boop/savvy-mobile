import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/shopping/shopping_messages.dart';

/// SPEC-023 — the checkout/transfer-to-inventory snackbar must never claim
/// a Finance booking that does not exist (see shopping_messages.dart).
void main() {
  group('purchaseMessage', () {
    test('never implies a Finance booking that does not exist', () {
      final message = purchaseMessage('Milch', 2.5);

      expect(message, 'Milch → Kühlschrank verschoben · 2.50 € Inventarwert erfasst.');
      expect(message, isNot(contains('Finanzen')));
      expect(message, isNot(contains('gebucht')));
    });
  });
}

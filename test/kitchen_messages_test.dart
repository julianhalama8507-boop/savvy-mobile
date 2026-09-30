import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';
import 'package:savvy/features/kitchen/kitchen_messages.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

/// SPEC-022A.3 mandatory scenarios 39-40 — the exact consume/discard
/// snackbar copy. Extracted as pure functions from KitchenScreen so the
/// truth rules are testable without pumping the whole screen.
void main() {
  group('consumeMessage', () {
    test('never implies a Finance booking that does not exist', () {
      final message = consumeMessage('Milch');

      expect(message, 'Milch verzehrt · Bestand aktualisiert.');
      expect(message, isNot(contains('gebucht')));
      expect(message, isNot(contains('€')));
    });

    test('states the household debt only when the backend reported one', () {
      const notice = HouseholdObligationNotice(
        amountEur: 2.5,
        creditorName: 'Max',
      );
      expect(
        consumeMessage('Skyr', obligation: notice),
        'Skyr verzehrt · Bestand aktualisiert. Du schuldest Max 2,50 €.',
      );
      expect(consumeMessage('Skyr'), isNot(contains('schuldest')));
    });

    test('ConsumeResult parses the obligation and treats absence as none', () {
      Map<String, dynamic> json(Object? obligation) => {
        'id': 1,
        'user_id': 1,
        'item_name': 'Skyr',
        'amount': 250.0,
        'unit': 'g',
        'price_per_unit': 0.01,
        'household_obligation': obligation,
      };
      final withDebt = ConsumeResult.fromJson(
        json({'amount_eur': 2.5, 'creditor_name': 'Max'}),
      );
      expect(withDebt.obligation?.amountEur, 2.5);
      expect(withDebt.obligation?.creditorName, 'Max');
      expect(ConsumeResult.fromJson(json(null)).obligation, isNull);
    });
  });

  group('discardMessage', () {
    DiscardResult result({
      required bool wasted,
      double lossEur = 0.0,
      required FactKnowledge lossKnowledge,
    }) =>
        DiscardResult(
          itemId: 1,
          wasted: wasted,
          lossEur: lossEur,
          lossKnowledge: lossKnowledge,
        );

    test('a known positive loss shows the exact confirmed figure', () {
      final message = discardMessage(
        'Joghurt',
        result(wasted: true, lossEur: 3.4, lossKnowledge: FactKnowledge.known),
      );

      expect(message, 'Joghurt entsorgt · −3.40 € Warenwert.');
    });

    test('(39) an unknown loss does NOT show "0,00 € loss" -- shows honest '
        '"Warenwert unbekannt" instead', () {
      final message = discardMessage(
        'Rätselartikel',
        result(
            wasted: true, lossEur: 0.0, lossKnowledge: FactKnowledge.unknown),
      );

      expect(message, isNot(contains('0,00')));
      expect(message, isNot(contains('0.00')));
      expect(message, 'Rätselartikel entsorgt · Warenwert unbekannt.');
    });

    test('a legacy loss shows "nicht bestätigt", never presented as '
        'confirmed truth', () {
      final message = discardMessage(
        'Altartikel',
        result(
            wasted: true, lossEur: 5.0, lossKnowledge: FactKnowledge.legacy),
      );

      expect(message, isNot(contains('5.00')));
      expect(message, 'Altartikel entsorgt · Warenwert nicht bestätigt.');
    });

    test('a non-waste discard never claims a financial loss', () {
      final message = discardMessage(
        'Fehleintrag',
        result(
            wasted: false, lossEur: 0.0, lossKnowledge: FactKnowledge.known),
      );

      expect(message, 'Fehleintrag entsorgt.');
      expect(message, isNot(contains('Warenwert')));
    });

    test('(40) no message anywhere claims a Finance/Waste-Engine booking',
        () {
      final messages = [
        discardMessage('A', result(wasted: true, lossEur: 1.0, lossKnowledge: FactKnowledge.known)),
        discardMessage('B', result(wasted: true, lossEur: 0.0, lossKnowledge: FactKnowledge.unknown)),
        discardMessage('C', result(wasted: true, lossEur: 0.0, lossKnowledge: FactKnowledge.legacy)),
        discardMessage('D', result(wasted: false, lossEur: 0.0, lossKnowledge: FactKnowledge.known)),
        consumeMessage('E'),
      ];

      for (final message in messages) {
        expect(message, isNot(contains('Finanzen')));
        expect(message, isNot(contains('Waste-Engine')));
        expect(message, isNot(contains('gebucht')));
      }
    });
  });
}

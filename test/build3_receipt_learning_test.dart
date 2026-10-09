import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';

/// Build 3 - shared receipt learning on the client: a mapping other users
/// confirmed is only ever a PREFILL of the editable review, a conflicted
/// mapping is never applied on its own, and the confirmed purchase states how
/// it was captured.

PurchaseDraftLine _receiptLine({
  String id = 'l1',
  String? name = 'ERBSEN PROT.',
  String label = 'ERBSEN PROT.',
}) => PurchaseDraftLine(
  id: id,
  source: PurchaseLineSource.receipt,
  rawText: label,
  itemName: name,
  amount: 1,
  unit: 'Stk',
  lineTotal: 2.49,
  isFood: true,
  receiptLabel: label,
);

PurchaseDraftLine _line(String id, PurchaseLineSource source) =>
    PurchaseDraftLine(
      id: id,
      source: source,
      itemName: 'Artikel $id',
      amount: 1,
      unit: 'Stk',
      isFood: true,
    );

void main() {
  group('contract', () {
    test('a shared mapping is parsed with its source and backing', () {
      final hit = ReceiptMemoryHit.fromJson({
        'receipt_label': 'ERBSEN PROT.',
        'match': {
          'source': 'global_alias',
          'display_name': 'Vly Joghurt',
          'barcode': null,
          'package_size_amount': null,
          'package_size_unit': null,
          'confirmation_count': 4,
        },
        'expiry_suggestion': null,
        'conflicting_suggestions': <dynamic>[],
      });
      expect(hit.match!.source, 'global_alias');
      expect(hit.match!.displayName, 'Vly Joghurt');
      expect(hit.conflictingSuggestions, isEmpty);
    });

    test('a conflict carries candidates and NO match', () {
      final hit = ReceiptMemoryHit.fromJson({
        'receipt_label': 'ERBSEN PROT.',
        'match': null,
        'expiry_suggestion': null,
        'conflicting_suggestions': [
          {'display_name': 'Vly Joghurt', 'confirmation_count': 3},
          {'display_name': 'Erbsenprotein Pulver', 'confirmation_count': 2},
          // A blank candidate is not a suggestion.
          {'display_name': '  ', 'confirmation_count': 9},
        ],
      });
      expect(hit.match, isNull);
      expect(
        [for (final s in hit.conflictingSuggestions) s.displayName],
        ['Vly Joghurt', 'Erbsenprotein Pulver'],
      );
      expect(hit.conflictingSuggestions.first.confirmationCount, 3);
    });

    test('an older backend without the new field still parses', () {
      final hit = ReceiptMemoryHit.fromJson({
        'match': {'source': 'workspace_alias', 'display_name': 'Hafermilch'},
      });
      expect(hit.conflictingSuggestions, isEmpty);
      expect(hit.match!.source, 'workspace_alias');
    });
  });

  group('applying a hit to a receipt line', () {
    test('a shared mapping prefills the name and says where it came from', () {
      final line = applyReceiptMemory(
        _receiptLine(),
        const ReceiptMemoryHit(
          match: ReceiptMemoryMatch(
            source: 'global_alias',
            displayName: 'Vly Joghurt',
          ),
        ),
      );
      expect(line.itemName, 'Vly Joghurt');
      expect(line.memorySource, 'global_alias');
      expect(line.nameSuggestions, isEmpty);
      // The raw receipt text is kept: it is what a correction is learned from.
      expect(line.receiptLabel, 'ERBSEN PROT.');
      expect(line.rawText, 'ERBSEN PROT.');
    });

    test('a conflict applies NOTHING - it only offers the candidates', () {
      final before = _receiptLine();
      final line = applyReceiptMemory(
        before,
        const ReceiptMemoryHit(
          conflictingSuggestions: [
            ReceiptMemorySuggestion(
              displayName: 'Vly Joghurt',
              confirmationCount: 3,
            ),
            ReceiptMemorySuggestion(
              displayName: 'Erbsenprotein Pulver',
              confirmationCount: 2,
            ),
          ],
        ),
      );
      expect(line.itemName, before.itemName, reason: 'no winner is chosen');
      expect(line.memorySource, isNull);
      expect(line.barcode, isNull);
      expect(line.nameSuggestions, ['Vly Joghurt', 'Erbsenprotein Pulver']);
    });

    test('the user\'s own choice settles the conflict', () {
      final conflicted = applyReceiptMemory(
        _receiptLine(),
        const ReceiptMemoryHit(
          conflictingSuggestions: [
            ReceiptMemorySuggestion(displayName: 'A', confirmationCount: 1),
            ReceiptMemorySuggestion(displayName: 'B', confirmationCount: 1),
          ],
        ),
      );
      // Picking a candidate ...
      final picked = conflicted.copyWith(itemName: 'B');
      expect(picked.itemName, 'B');
      expect(picked.nameSuggestions, isEmpty);
      // ... or typing something else entirely: explicit input always wins.
      final typed = conflicted.copyWith(itemName: 'Etwas ganz anderes');
      expect(typed.nameSuggestions, isEmpty);
      // An unrelated edit keeps the open question visible.
      final repriced = conflicted.copyWith(lineTotal: 1.99);
      expect(repriced.nameSuggestions, ['A', 'B']);
    });

    test('no hit changes nothing', () {
      final before = _receiptLine();
      final after = applyReceiptMemory(before, const ReceiptMemoryHit());
      expect(after.itemName, before.itemName);
      expect(after.nameSuggestions, isEmpty);
      expect(applyReceiptMemory(before, null), same(before));
    });
  });

  group('purchase origin', () {
    PurchaseDraft draft(List<PurchaseDraftLine> lines) =>
        PurchaseDraft(lines: lines, idempotencyKey: 'key-1');

    test('is a fact about the confirmed lines', () {
      expect(
        draft([
          _line('a', PurchaseLineSource.receipt),
          _line('b', PurchaseLineSource.manual),
        ]).origin,
        'receipt',
      );
      expect(
        draft([
          _line('a', PurchaseLineSource.barcode),
          _line('b', PurchaseLineSource.barcode),
        ]).origin,
        'barcode',
      );
      expect(
        draft([
          _line('a', PurchaseLineSource.barcode),
          _line('b', PurchaseLineSource.manual),
        ]).origin,
        'manual',
      );
      expect(draft([_line('a', PurchaseLineSource.manual)]).origin, 'manual');
      expect(draft(const []).origin, isNull);
    });

    test('is sent with the confirmed purchase and only then', () {
      final body =
          draft([
            _line('a', PurchaseLineSource.receipt),
          ]).toConfirmRequestJson();
      expect(body['origin'], 'receipt');
      expect(body['idempotency_key'], 'key-1');
      expect(
        draft(const []).toConfirmRequestJson().containsKey('origin'),
        isFalse,
      );
      // The backend only knows these capture origins from the client.
      for (final source in PurchaseLineSource.values) {
        expect(const {
          'receipt',
          'barcode',
          'manual',
        }, contains(draft([_line('x', source)]).origin));
      }
    });
  });
}

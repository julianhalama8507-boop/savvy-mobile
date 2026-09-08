import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';

/// SPEC-022A.3 — the shared epistemic-truth parser. Mandatory scenarios
/// 1-6 from the spec: `true`/`false`/`null`/missing/malformed for the
/// backend's `X_known` wire contract, generalized here since every one of
/// price/storage/meal-prep/loss uses this exact same parser.
void main() {
  group('FactKnowledge.fromApi', () {
    test('(1) true -> known', () {
      expect(FactKnowledge.fromApi(true), FactKnowledge.known);
    });

    test('(2) false -> unknown', () {
      expect(FactKnowledge.fromApi(false), FactKnowledge.unknown);
    });

    test('(3) null -> legacy', () {
      expect(FactKnowledge.fromApi(null), FactKnowledge.legacy);
    });

    test('(4) a missing key (Map lookup produces Dart null) -> legacy', () {
      final json = <String, dynamic>{};
      expect(FactKnowledge.fromApi(json['price_per_unit_known']),
          FactKnowledge.legacy);
    });

    test('(5) a malformed non-bool/non-null marker fails parsing, never '
        'silently becomes legacy', () {
      expect(() => FactKnowledge.fromApi('true'), throwsFormatException);
      expect(() => FactKnowledge.fromApi(1), throwsFormatException);
      expect(() => FactKnowledge.fromApi(0), throwsFormatException);
      expect(() => FactKnowledge.fromApi(<String, dynamic>{}),
          throwsFormatException);
      expect(() => FactKnowledge.fromApi(<dynamic>[]), throwsFormatException);
    });

    test('isConfirmed is true only for known', () {
      expect(FactKnowledge.known.isConfirmed, isTrue);
      expect(FactKnowledge.unknown.isConfirmed, isFalse);
      expect(FactKnowledge.legacy.isConfirmed, isFalse);
    });
  });
}

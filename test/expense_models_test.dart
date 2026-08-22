import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/finance/models/finance_models.dart';

/// SPEC-014B: the new Expense/ExpenseSplit model layer, plus the
/// request-building logic that turns a user's explicit split choice into
/// the exact JSON body the backend contract expects. No test here computes
/// or asserts an authoritative balance — that's the backend's job; these
/// only check that client *intent* is serialized faithfully.
void main() {
  const julian = 'b3b4b9c2-1111-4a11-9a11-000000000001';
  const alex = 'b3b4b9c2-1111-4a11-9a11-000000000002';

  group('Expense.fromJson', () {
    test('parses a personal (no-split) expense truthfully', () {
      final expense = Expense.fromJson({
        'id': 'e1',
        'workspace_id': 'user-7-workspace',
        'owner_id': 7,
        'payer_member_id': julian,
        'amount': 9.0,
        'occurred_at': '2026-08-21',
        'description': 'Personal',
        'category': null,
        'split': null,
      });
      expect(expense.split, isNull);
      expect(expense.payerMemberId, julian);
      expect(expense.amount, 9.0);
    });

    test('parses a resolved equal split with shares', () {
      final expense = Expense.fromJson({
        'id': 'e2',
        'workspace_id': 'user-7-workspace',
        'owner_id': 7,
        'payer_member_id': julian,
        'amount': 20.0,
        'occurred_at': '2026-08-21',
        'description': 'Shared',
        'category': null,
        'split': {
          'mode': 'equal',
          'shares': [
            {'member_id': julian, 'amount': 10.0},
            {'member_id': alex, 'amount': 10.0},
          ],
        },
      });
      expect(expense.split, isNotNull);
      expect(expense.split!.mode, 'equal');
      expect(expense.split!.shares, hasLength(2));
      expect(expense.split!.shares.first.memberId, julian);
      expect(expense.split!.shares.first.amount, 10.0);
    });

    test('a pre-SPEC-014B row with no payer_member_id parses truthfully as null, never fabricated', () {
      final expense = Expense.fromJson({
        'id': 'e3',
        'workspace_id': 'user-7-workspace',
        'owner_id': 7,
        'payer_member_id': null,
        'amount': 5.0,
        'occurred_at': '2026-08-21',
        'description': 'Legacy row',
        'category': null,
        'split': null,
      });
      expect(expense.payerMemberId, isNull);
    });
  });

  group('EqualSplitInput.toRequestJson', () {
    test('serializes mode and participant ids exactly, no computed amounts', () {
      const input = EqualSplitInput([julian, alex]);
      final json = input.toRequestJson();
      expect(json['mode'], 'equal');
      expect(json['participant_member_ids'], [julian, alex]);
      // Client never computes/sends a per-member amount for equal split —
      // that's the backend's job (see money.py::equal_split_cents).
      expect(json.containsKey('shares'), isFalse);
    });
  });

  group('ExactSplitInput.toRequestJson', () {
    test('serializes each member/amount pair the user entered', () {
      const input = ExactSplitInput({julian: 7.0, alex: 5.0});
      final json = input.toRequestJson();
      expect(json['mode'], 'exact');
      final shares = (json['shares'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(shares, hasLength(2));
      expect(
        shares.any((s) => s['member_id'] == julian && s['amount'] == 7.0),
        isTrue,
      );
      expect(
        shares.any((s) => s['member_id'] == alex && s['amount'] == 5.0),
        isTrue,
      );
    });
  });
}

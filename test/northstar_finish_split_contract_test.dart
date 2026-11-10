import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';

/// FPD-02 rule 5-8 (client contract): a finish request carries a `split` only
/// when the person explicitly chose one; an old-style request is byte-for-byte
/// what it was.
void main() {
  const finish = NorthstarFinishRequest(
    finishKey: 'k',
    scope: NorthstarShoppingScope.household,
    lines: [],
  );

  test('without a split the request is unchanged', () {
    expect(finish.toJson().containsKey('split'), isFalse);
  });

  test('an explicit split is sent as participants + shared line positions', () {
    const withSplit = NorthstarFinishRequest(
      finishKey: 'k',
      scope: NorthstarShoppingScope.household,
      lines: [],
      split: NorthstarFinishSplit(
        participantMemberIds: ['m1', 'm2'],
        sharedLineIndexes: [0, 2],
      ),
    );
    expect(withSplit.toJson()['split'], {
      'participant_member_ids': ['m1', 'm2'],
      'shared_line_indexes': [0, 2],
    });
  });
}

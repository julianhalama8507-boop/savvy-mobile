import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/finance/models/finance_models.dart';

/// SPEC-011D: current-user identity and participation in the WG ledger
/// must be based on stable member IDs, never on matching display-name text
/// against the literal string "du", and the personal Finance card must
/// only ever represent entries the current member actually participates
/// in — never a settlement between two OTHER workspace members.
///
/// These tests exercise the model-layer parsing + derivation logic
/// directly (no widget pump needed) against realistic backend payload
/// shapes, using a three-member scenario (Julian, Alex, Mia) matching the
/// CTO's example.
void main() {
  const julian = 'b3b4b9c2-1111-4a11-9a11-000000000001';
  const alex = 'b3b4b9c2-1111-4a11-9a11-000000000002';
  const mia = 'b3b4b9c2-1111-4a11-9a11-000000000003';

  FinanceOverview overviewWith(List<Map<String, dynamic>> settlements) {
    final ledgerStatus = LedgerStatus.fromJson({
      'workspace_id': 'user-7-workspace',
      'current_member_id': julian,
      'members': [
        {'id': julian, 'name': 'Julian', 'balance': 0.0},
        {'id': alex, 'name': 'Alex', 'balance': 0.0},
        {'id': mia, 'name': 'Mia', 'balance': 0.0},
      ],
      'settlements': settlements,
    });
    return FinanceOverview(
      // These ledger-identity tests don't care about the finance figures
      // themselves, but FinanceStatus.fromJson is strict about its four
      // backend-required fields (P1-D correction) — an empty map would now
      // throw, so a complete, explicit (if uninteresting) payload is given.
      status: FinanceStatus.fromJson(const {
        'budget': 0.0,
        'spent': 0.0,
        'remaining': 0.0,
        'daily_allowance': 0.0,
      }),
      efficiency: Efficiency.fromJson(const {'spending_last_7_days': []}),
      ledgerStatus: ledgerStatus,
    );
  }

  group('LedgerStatus.fromJson identity', () {
    test(
      'current_member_id is a real UUID string, not inferred from names',
      () {
        final status = LedgerStatus.fromJson({
          'workspace_id': 'user-7-workspace',
          'current_member_id': julian,
          'members': [
            {'id': julian, 'name': 'Julian', 'balance': 20.0},
            {'id': alex, 'name': 'Alex', 'balance': -20.0},
          ],
          'settlements': [
            {
              'from_member_id': alex,
              'to_member_id': julian,
              'from_name': 'Alex',
              'to_name': 'Julian',
              'amount': 20.0,
            },
          ],
        });

        expect(status.currentMemberId, julian);
        expect(status.entries, hasLength(1));
      },
    );

    test(
      'missing current_member_id parses to an empty string, never a guess',
      () {
        final status = LedgerStatus.fromJson({
          'workspace_id': 'user-7-workspace',
          'members': [],
          'settlements': [],
        });
        expect(status.currentMemberId, '');
      },
    );
  });

  group('LedgerEntry identity — ID-based, never display-text-based', () {
    test('debtorIsMe/creditorIsMe compare member IDs, not names', () {
      final iAmOwed = LedgerEntry.fromSettlement({
        'from_member_id': alex,
        'to_member_id': julian,
        'from_name': 'Alex',
        'to_name': 'Julian', // a real display name — never "du".
        'amount': 20.0,
      });

      expect(iAmOwed.debtorIsMe(julian), isFalse);
      expect(iAmOwed.creditorIsMe(julian), isTrue);
      // Display names never equal the literal string "du" — asserting this
      // documents exactly why the old text-match approach always failed.
      expect(iAmOwed.debtor.toLowerCase(), isNot('du'));
      expect(iAmOwed.creditor.toLowerCase(), isNot('du'));
    });

    test('the reverse direction correctly flips iOwe', () {
      final iOwe = LedgerEntry.fromSettlement({
        'from_member_id': julian,
        'to_member_id': alex,
        'from_name': 'Julian',
        'to_name': 'Alex',
        'amount': 12.5,
      });

      expect(iOwe.debtorIsMe(julian), isTrue);
      expect(iOwe.creditorIsMe(julian), isFalse);
    });

    test(
      'a display name that happens to literally be "du" (e.g. a member '
      'named "Du") must NOT be treated as identity — only the ID matters',
      () {
        // Regression guard for the exact bug the CTO flagged: if identity
        // were still derived from text, a household member literally named
        // "Du" would be misidentified as the current user. It must not be.
        final entry = LedgerEntry.fromSettlement({
          'from_member_id': alex,
          'to_member_id': julian,
          'from_name': 'Du', // a real person's chosen display name
          'to_name': 'Julian',
          'amount': 5.0,
        });

        // "Du" here is Alex's real name, and Alex is NOT the current user
        // (`julian`) — ID-based identity gets this right regardless of what
        // the display name happens to say.
        expect(entry.debtorIsMe(julian), isFalse);
        expect(entry.creditorIsMe(julian), isTrue);
      },
    );

    test(
      'duplicate display names do not affect identity — only IDs decide',
      () {
        // Two members could plausibly share a display name in the real app;
        // identity must still resolve correctly from IDs alone.
        final entry = LedgerEntry.fromSettlement({
          'from_member_id': alex,
          'to_member_id': mia,
          'from_name': 'Julian', // same text as the actual current user's name
          'to_name': 'Julian',
          'amount': 8.0,
        });

        expect(entry.debtorIsMe(julian), isFalse);
        expect(entry.creditorIsMe(julian), isFalse);
        expect(entry.isRelevantTo(julian), isFalse);
      },
    );
  });

  group('Required scenario 1 — current member is debtor', () {
    test(
      'entry is relevant, direction is "Du schuldest...", contributes negative net',
      () {
        final overview = overviewWith([
          {
            'from_member_id': julian,
            'to_member_id': alex,
            'from_name': 'Julian',
            'to_name': 'Alex',
            'amount': 10.0,
          },
        ]);

        final entry = overview.myOpenSettlements.single;
        expect(entry.isRelevantTo(julian), isTrue);
        expect(entry.debtorIsMe(julian), isTrue);
        expect(entry.creditorIsMe(julian), isFalse);

        expect(overview.myOpenSettlements, hasLength(1));
        expect(netBalanceFor(julian, overview.myOpenSettlements), -10.0);
        // Settlement action may be shown: WgLedgerCard renders a button for
        // every entry in openEntries, and this entry belongs in that list.
        expect(overview.myOpenSettlements.contains(entry), isTrue);
      },
    );
  });

  group('Required scenario 2 — current member is creditor', () {
    test(
      'entry is relevant, direction is "...schuldet dir", contributes positive net',
      () {
        final overview = overviewWith([
          {
            'from_member_id': alex,
            'to_member_id': julian,
            'from_name': 'Alex',
            'to_name': 'Julian',
            'amount': 30.0,
          },
        ]);

        final entry = overview.myOpenSettlements.single;
        expect(entry.isRelevantTo(julian), isTrue);
        expect(entry.debtorIsMe(julian), isFalse);
        expect(entry.creditorIsMe(julian), isTrue);

        expect(overview.myOpenSettlements, hasLength(1));
        expect(netBalanceFor(julian, overview.myOpenSettlements), 30.0);
        expect(overview.myOpenSettlements.contains(entry), isTrue);
      },
    );
  });

  group('Required scenario 3 — current member is neither participant', () {
    test(
      'entry is NOT relevant, does not render, contributes zero, no settle action',
      () {
        final overview = overviewWith([
          {
            'from_member_id': alex,
            'to_member_id': mia,
            'from_name': 'Alex',
            'to_name': 'Mia',
            'amount': 100.0,
          },
        ]);

        final rawEntry = overview.openLedger.single;
        expect(rawEntry.isRelevantTo(julian), isFalse);

        // Does NOT render in the personal Ledger card.
        expect(overview.myOpenSettlements, isEmpty);

        // Contributes zero to personal net balance.
        expect(netBalanceFor(julian, overview.openLedger), 0.0);
        expect(netBalanceFor(julian, overview.myOpenSettlements), 0.0);

        // No settlement action exposed: the entry never reaches the list
        // WgLedgerCard iterates to build its buttons.
        expect(overview.myOpenSettlements.contains(rawEntry), isFalse);
      },
    );
  });

  group('Required scenario 4 — mixed ledger', () {
    test('one debt from current user + one credit to current user + one '
        'third-party entry: only the first two affect personal net balance, '
        'third-party entry is ignored by the personal card', () {
      final overview = overviewWith([
        // Julian owes Alex 10.
        {
          'from_member_id': julian,
          'to_member_id': alex,
          'from_name': 'Julian',
          'to_name': 'Alex',
          'amount': 10.0,
        },
        // Mia owes Julian 30.
        {
          'from_member_id': mia,
          'to_member_id': julian,
          'from_name': 'Mia',
          'to_name': 'Julian',
          'amount': 30.0,
        },
        // Alex owes Mia 100 — involves neither party being Julian.
        {
          'from_member_id': alex,
          'to_member_id': mia,
          'from_name': 'Alex',
          'to_name': 'Mia',
          'amount': 100.0,
        },
      ]);

      // Full workspace-wide ledger still has all three (backend behavior
      // preserved, not destroyed).
      expect(overview.openLedger, hasLength(3));

      // Personal card only shows the two entries that involve Julian.
      expect(overview.myOpenSettlements, hasLength(2));
      expect(
        overview.myOpenSettlements.every((e) => e.isRelevantTo(julian)),
        isTrue,
      );

      // Net balance: -10 (Julian owes Alex) + 30 (Mia owes Julian) = +20.
      // The Alex <-> Mia settlement contributes exactly zero.
      expect(netBalanceFor(julian, overview.myOpenSettlements), 20.0);
      expect(netBalanceFor(julian, overview.openLedger), 20.0);
    });
  });

  group('Required scenario 5 — identity uses IDs, never display names', () {
    test(
      'duplicate/confusing names ("Du", "Julian" reused) do not change participation',
      () {
        final overview = overviewWith([
          // Alex (named "Du") owes Mia — neither is Julian, despite the name.
          {
            'from_member_id': alex,
            'to_member_id': mia,
            'from_name': 'Du',
            'to_name': 'Mia',
            'amount': 15.0,
          },
          // Mia owes Julian — real participation, correctly named "Julian".
          {
            'from_member_id': mia,
            'to_member_id': julian,
            'from_name': 'Mia',
            'to_name': 'Julian',
            'amount': 5.0,
          },
        ]);

        expect(overview.myOpenSettlements, hasLength(1));
        expect(overview.myOpenSettlements.single.creditor, 'Julian');
        expect(netBalanceFor(julian, overview.myOpenSettlements), 5.0);
      },
    );
  });

  group('FinanceStatus.fromJson — P1-D contract correction', () {
    Map<String, dynamic> validPayload() => {
      'budget': 400.0,
      'spent': 123.45,
      'remaining': 276.55,
      'daily_allowance': 18.0,
    };

    test('parses all four current backend fields correctly', () {
      final status = FinanceStatus.fromJson(validPayload());
      expect(status.budget, 400.0);
      expect(status.spent, 123.45);
      expect(status.remaining, 276.55);
      expect(status.dailyAllowance, 18.0);
    });

    test('missing "budget" fails loudly instead of defaulting to zero', () {
      final payload = validPayload()..remove('budget');
      expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
    });

    test('missing "spent" fails loudly instead of defaulting to zero', () {
      final payload = validPayload()..remove('spent');
      expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
    });

    test('missing "remaining" fails loudly instead of defaulting to zero', () {
      final payload = validPayload()..remove('remaining');
      expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
    });

    test(
      'missing "daily_allowance" fails loudly instead of defaulting to zero',
      () {
        final payload = validPayload()..remove('daily_allowance');
        expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
      },
    );

    test(
      'an explicit null on a required field fails loudly, never becomes 0',
      () {
        final payload = validPayload();
        payload['remaining'] = null;
        expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
      },
    );

    test('a wrong (non-numeric) type fails loudly', () {
      final payload = validPayload();
      payload['budget'] = 'not-a-number';
      expect(() => FinanceStatus.fromJson(payload), throwsFormatException);
    });

    test('integer JSON numbers are accepted and normalized to double', () {
      final status = FinanceStatus.fromJson(const {
        'budget': 400,
        'spent': 100,
        'remaining': 300,
        'daily_allowance': 20,
      });
      expect(status.budget, 400.0);
      expect(status.spent, 100.0);
      expect(status.remaining, 300.0);
      expect(status.dailyAllowance, 20.0);
    });

    test(
      'the retired Asset-era fields are no longer part of serialization',
      () {
        final status = FinanceStatus.fromJson(validPayload());
        final json = status.toJson();
        expect(json.containsKey('asset_purchases_month'), isFalse);
        expect(json.containsKey('inventory_asset_value'), isFalse);
        expect(
          json.keys,
          containsAll(<String>[
            'budget',
            'spent',
            'remaining',
            'daily_allowance',
          ]),
        );
        expect(json.keys, hasLength(4));
      },
    );
  });

  group('Efficiency.fromJson — waste tracking honesty flag', () {
    test(
      'waste_tracking_available defaults to false when the backend omits it',
      () {
        final efficiency = Efficiency.fromJson({
          'consumed_eur': 25.0,
          'wasted_eur': 0.0,
          'efficiency_pct': 1.0,
          'spending_last_7_days': [],
        });
        expect(efficiency.wasteTrackingAvailable, isFalse);
      },
    );

    test('explicit false is parsed as false, not coerced to true', () {
      final efficiency = Efficiency.fromJson({
        'consumed_eur': 25.0,
        'wasted_eur': 0.0,
        'efficiency_pct': 1.0,
        'waste_tracking_available': false,
        'spending_last_7_days': [],
      });
      expect(efficiency.wasteTrackingAvailable, isFalse);
      expect(efficiency.consumedEur, 25.0);
    });
  });
}

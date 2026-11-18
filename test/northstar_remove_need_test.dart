import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';

import 'support/fake_session_controller.dart';
import 'support/northstar_fixtures.dart';

/// "Entfernen" on the Northstar list: offered on a row made of exactly ONE
/// removable Need, and - for an AGGREGATED row - only as an explicit choice
/// among the entries the backend marks removable that can be told apart. It
/// runs the existing `remove_shopping_item` command; the list is re-read
/// afterwards and only a real cancellation is ever reported as removed.
const _viewer = 1; // FakeSessionController's user

Map<String, dynamic> _alloc(
  String id, {
  bool removable = false,
  int? owner,
  double amount = 1000.0,
  bool presence = false,
}) => {
  'need_id': id,
  'owner_id': owner,
  'amount': amount,
  'unit': 'ml',
  'removable': removable,
  if (presence) 'presence': true,
};

Map<String, dynamic> _row(String name, List<Map<String, dynamic>> allocations) =>
    projectionItemJson(
      key: '${name.toLowerCase()}:ml',
      name: name,
      unit: 'ml',
      buy: 1000,
      packageSize: null,
      packages: null,
      allocations: allocations,
    );

Map<String, dynamic> _result({
  bool executed = true,
  bool replayed = false,
  String? reason,
}) => {
  'executed': executed,
  'replayed': replayed,
  'preparation': {
    'status': executed ? 'confirmation_required' : 'needs_resolution',
    'next_action': executed ? 'confirm_then_execute' : 'none',
    'resolution_reason': reason,
    'target': <String, dynamic>{},
  },
};

class _Rig {
  _Rig(this.northstar, this.commands, this.container);
  final FakeNorthstarRepository northstar;
  final FakeCommandRepository commands;
  final ProviderContainer container;
  final Set<String> removed = {};
}

/// The backend's rows. A cancelled Need is simply no longer reported.
final _backendRows = <Map<String, dynamic>>[
  // ONE manual Need the person may remove
  _row('Hafermilch', [_alloc('need-manual', removable: true)]),
  // ONE plan-derived / foreign Need: the backend says no
  _row('Reis', [_alloc('need-plan')]),
  // aggregated: one removable entry + one plan-derived entry
  _row('Käse', [_alloc('need-k1', removable: true), _alloc('need-k2')]),
  // aggregated: two removable entries that read differently + a plan entry +
  // another member's entry
  _row('Joghurt', [
    _alloc('need-m1', removable: true, amount: 2000),
    _alloc('need-m2', removable: true, owner: _viewer, amount: 500),
    _alloc('need-m3'),
    _alloc('need-m4', owner: 9, amount: 300),
  ]),
  // aggregated: two removable entries that read EXACTLY the same
  _row('Quark', [
    _alloc('need-t1', removable: true),
    _alloc('need-t2', removable: true),
  ]),
  // aggregated: a twin pair + one distinguishable entry
  _row('Hafer', [
    _alloc('need-x1', removable: true),
    _alloc('need-x2', removable: true),
    _alloc('need-x3', removable: true, owner: _viewer, amount: 500),
  ]),
  // aggregated: nothing removable at all
  _row('Brot', [_alloc('need-b1'), _alloc('need-b2')]),
];

Future<_Rig> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final northstar = FakeNorthstarRepository();
  final commands = FakeCommandRepository();
  late _Rig rig;
  northstar.onFetch = (scope) async {
    final items = <Map<String, dynamic>>[];
    for (final row in _backendRows) {
      final allocations = [
        for (final a in row['allocations'] as List)
          if (!rig.removed.contains((a as Map)['need_id'])) a,
      ];
      if (allocations.isNotEmpty) items.add({...row, 'allocations': allocations});
    }
    return projectionJson(scope: scope.wire, items: items);
  };
  final container = ProviderContainer(overrides: [
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    commandRepositoryProvider.overrideWithValue(commands),
    activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    sessionControllerProvider.overrideWith(FakeSessionController.new),
  ]);
  addTearDown(container.dispose);
  rig = _Rig(northstar, commands, container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: NorthstarShoppingScreen()),
    ),
  );
  await tester.pump();
  await tester.pump();
  return rig;
}

Finder _remove(String key) => find.byKey(Key('northstar-remove-$key'));
Finder _pick(String needId) => find.byKey(Key('northstar-remove-pick-$needId'));
Finder get _confirm => find.byKey(const Key('northstar-remove-confirm'));

Future<void> _confirmRemoval(WidgetTester tester, String key) async {
  await tester.tap(_remove(key));
  await tester.pumpAndSettle();
  await tester.tap(_confirm);
  await tester.pumpAndSettle();
}

Future<void> _pickAndConfirm(
  WidgetTester tester,
  String rowKey,
  String needId,
) async {
  await tester.tap(_remove(rowKey));
  await tester.pumpAndSettle();
  await tester.tap(_pick(needId));
  await tester.pumpAndSettle();
  await tester.tap(_confirm);
  await tester.pumpAndSettle();
}

void main() {
  group('a row of exactly ONE Need', () {
    testWidgets('"Entfernen" is offered only when the backend says removable',
        (tester) async {
      await _pump(tester);

      expect(_remove('hafermilch:ml'), findsOneWidget);
      expect(_remove('reis:ml'), findsNothing,
          reason: 'a plan-derived / foreign Need is never offered');
    });

    testWidgets('cancelling the question sends nothing', (tester) async {
      final rig = await _pump(tester);

      await tester.tap(_remove('hafermilch:ml'));
      await tester.pumpAndSettle();
      expect(find.text('„Hafermilch“ von der Einkaufsliste entfernen?'),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('northstar-remove-cancel')));
      await tester.pumpAndSettle();

      expect(rig.commands.executed, isEmpty);
      expect(find.text('Hafermilch'), findsOneWidget);
    });

    testWidgets('confirming runs remove_shopping_item for exactly that Need '
        'and the list then no longer shows it', (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (request) async {
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result();
      };
      final fetchesBefore = rig.northstar.fetchedScopes.length;

      await _confirmRemoval(tester, 'hafermilch:ml');

      final request = rig.commands.executed.single;
      expect(request.intent.intentType, CommandIntentType.removeShoppingItem);
      expect(request.context.focusedShoppingNeedId, 'need-manual');
      expect(request.context.surface, CommandSurface.shopping);
      expect(request.source, CommandSource.ui);
      expect(request.confirmed, isTrue);
      expect(request.idempotencyKey, isNotEmpty);
      expect(rig.northstar.fetchedScopes.length, greaterThan(fetchesBefore));
      expect(find.text('Hafermilch'), findsNothing);
      expect(find.text('„Hafermilch“ entfernt.'), findsOneWidget);
      expect(find.text('Reis'), findsOneWidget, reason: 'the other rows stay');
    });

    testWidgets('a refusal is shown as a refusal - never as removed - and the '
        'row stays', (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (_) async =>
          _result(executed: false, reason: 'derived_need_requires_meal_change');

      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(find.textContaining('geplanten Gericht'), findsOneWidget);
      expect(find.text('„Hafermilch“ entfernt.'), findsNothing);
      expect(find.text('Hafermilch'), findsOneWidget);
    });

    testWidgets('"already bought" is told as such and the list is refreshed',
        (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (_) async =>
          _result(executed: false, reason: 'need_already_fulfilled');
      final fetchesBefore = rig.northstar.fetchedScopes.length;

      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(find.text('Dieser Eintrag wurde schon gekauft.'), findsOneWidget);
      expect(find.text('„Hafermilch“ entfernt.'), findsNothing);
      expect(rig.northstar.fetchedScopes.length, greaterThan(fetchesBefore));
    });

    testWidgets('a failed request is shown as a failure and the row stays',
        (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (_) async =>
          throw const ApiException(message: 'Keine Verbindung zum Server.');

      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(find.text('Keine Verbindung zum Server.'), findsOneWidget);
      expect(find.text('„Hafermilch“ entfernt.'), findsNothing);
      expect(find.text('Hafermilch'), findsOneWidget);
    });

    testWidgets('a retry after a failure reuses the SAME idempotency key',
        (tester) async {
      final rig = await _pump(tester);
      var failNext = true;
      rig.commands.onExecute = (request) async {
        if (failNext) {
          failNext = false;
          throw const ApiException(message: 'Timeout', isConnectionError: true);
        }
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result(replayed: true);
      };

      await _confirmRemoval(tester, 'hafermilch:ml');
      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(rig.commands.executed, hasLength(2));
      expect(rig.commands.executed[1].idempotencyKey,
          rig.commands.executed[0].idempotencyKey);
      expect(find.text('Hafermilch'), findsNothing);
    });

    testWidgets('a replayed cancellation (already cancelled) counts as removed',
        (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (request) async {
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result(replayed: true);
      };

      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(find.text('„Hafermilch“ entfernt.'), findsOneWidget);
      expect(find.text('Hafermilch'), findsNothing);
    });

    testWidgets('a ticked row that is removed is also dropped from the '
        'selection', (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (request) async {
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result();
      };
      await tester.tap(find.byKey(const Key('northstar-row-hafermilch:ml')));
      await tester.pumpAndSettle();
      expect(
        rig.container.read(northstarShoppingControllerProvider).selectedKeys,
        contains('hafermilch:ml'),
      );

      await _confirmRemoval(tester, 'hafermilch:ml');

      expect(
        rig.container.read(northstarShoppingControllerProvider).selectedKeys,
        isNot(contains('hafermilch:ml')),
      );
    });
  });

  group('an AGGREGATED row (several Needs)', () {
    testWidgets('the action appears only when an entry can be picked',
        (tester) async {
      await _pump(tester);

      expect(_remove('käse:ml'), findsOneWidget, reason: 'one removable entry');
      expect(_remove('joghurt:ml'), findsOneWidget);
      expect(_remove('hafer:ml'), findsOneWidget,
          reason: 'a twin pair is hidden, the distinguishable entry remains');
      expect(_remove('quark:ml'), findsNothing,
          reason: 'two identical entries: no way to say which is meant');
      expect(_remove('brot:ml'), findsNothing,
          reason: 'nothing removable: plan-derived / foreign entries only');
    });

    testWidgets('the picker lists ONLY the removable entries, told apart by '
        'amount, unit and ownership - and sends nothing by itself',
        (tester) async {
      final rig = await _pump(tester);

      await tester.tap(_remove('joghurt:ml'));
      await tester.pumpAndSettle();

      expect(find.text('2000 ml · Haushalt'), findsOneWidget);
      expect(find.text('500 ml · Ich'), findsOneWidget);
      expect(_pick('need-m1'), findsOneWidget);
      expect(_pick('need-m2'), findsOneWidget);
      expect(_pick('need-m3'), findsNothing, reason: 'plan-derived: protected');
      expect(_pick('need-m4'), findsNothing,
          reason: "another member's entry: never offered");
      expect(find.text('300 ml · Mitglied'), findsNothing,
          reason: 'nothing about another member is shown');
      expect(find.byKey(const Key('northstar-remove-confirm')), findsNothing);
      expect(rig.commands.executed, isEmpty,
          reason: 'no entry is chosen for the person');
    });

    testWidgets('the person\'s explicit pick - not another entry - is what the '
        'command removes; the rest of the row stays', (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (request) async {
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result();
      };

      await _pickAndConfirm(tester, 'joghurt:ml', 'need-m2');

      final request = rig.commands.executed.single;
      expect(request.context.focusedShoppingNeedId, 'need-m2');
      expect(request.intent.intentType, CommandIntentType.removeShoppingItem);
      expect(request.source, CommandSource.ui);
      expect(request.confirmed, isTrue);
      expect(find.text('„Joghurt“ entfernt.'), findsOneWidget);
      // the row is re-read from the backend: it still exists with the others
      expect(find.text('Joghurt'), findsOneWidget);
      await tester.tap(_remove('joghurt:ml'));
      await tester.pumpAndSettle();
      expect(_pick('need-m2'), findsNothing, reason: 'the cancelled entry is gone');
      expect(_pick('need-m1'), findsOneWidget);
    });

    testWidgets('the confirmation names the picked entry', (tester) async {
      await _pump(tester);

      await tester.tap(_remove('joghurt:ml'));
      await tester.pumpAndSettle();
      await tester.tap(_pick('need-m1'));
      await tester.pumpAndSettle();

      expect(
        find.text('„Joghurt“ (2000 ml · Haushalt) von der Einkaufsliste entfernen?'),
        findsOneWidget,
      );
    });

    testWidgets('cancelling the picker or the question removes nothing',
        (tester) async {
      final rig = await _pump(tester);

      await tester.tap(_remove('joghurt:ml'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('northstar-remove-pick-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(_remove('joghurt:ml'));
      await tester.pumpAndSettle();
      await tester.tap(_pick('need-m1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('northstar-remove-cancel')));
      await tester.pumpAndSettle();

      expect(rig.commands.executed, isEmpty);
    });

    testWidgets('a single removable entry among plan entries is still an '
        'explicit pick, never an automatic removal', (tester) async {
      final rig = await _pump(tester);

      await tester.tap(_remove('käse:ml'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('northstar-remove-confirm')), findsNothing);
      expect(_pick('need-k1'), findsOneWidget);
      expect(_pick('need-k2'), findsNothing);
      expect(rig.commands.executed, isEmpty);
    });

    testWidgets('entries that read the same are not offered - and the picker '
        'says so', (tester) async {
      await _pump(tester);

      await tester.tap(_remove('hafer:ml'));
      await tester.pumpAndSettle();

      expect(_pick('need-x3'), findsOneWidget);
      expect(_pick('need-x1'), findsNothing);
      expect(_pick('need-x2'), findsNothing);
      expect(find.byKey(const Key('northstar-remove-indistinguishable')),
          findsOneWidget);
    });

    testWidgets('a refusal after the pick is shown as a refusal, not as '
        'removed', (tester) async {
      final rig = await _pump(tester);
      rig.commands.onExecute = (_) async =>
          _result(executed: false, reason: 'need_not_cancellable');

      await _pickAndConfirm(tester, 'joghurt:ml', 'need-m1');

      expect(find.text('Diesen Eintrag kannst du nicht entfernen.'),
          findsOneWidget);
      expect(find.text('„Joghurt“ entfernt.'), findsNothing);
    });

    testWidgets('a failed request keeps the entry; the retry of the SAME pick '
        'reuses the key, another entry gets its own', (tester) async {
      final rig = await _pump(tester);
      var failNext = true;
      rig.commands.onExecute = (request) async {
        if (failNext) {
          failNext = false;
          throw const ApiException(message: 'Timeout', isConnectionError: true);
        }
        rig.removed.add(request.context.focusedShoppingNeedId!);
        return _result();
      };

      await _pickAndConfirm(tester, 'joghurt:ml', 'need-m1');
      expect(find.text('Timeout'), findsOneWidget);
      expect(find.text('„Joghurt“ entfernt.'), findsNothing);
      await _pickAndConfirm(tester, 'joghurt:ml', 'need-m1');

      expect(rig.commands.executed, hasLength(2));
      expect(rig.commands.executed[1].idempotencyKey,
          rig.commands.executed[0].idempotencyKey);
      expect(rig.commands.executed[1].context.focusedShoppingNeedId, 'need-m1');
      await _pickAndConfirm(tester, 'joghurt:ml', 'need-m2');
      expect(rig.commands.executed[2].context.focusedShoppingNeedId, 'need-m2');
      expect(rig.commands.executed[2].idempotencyKey,
          isNot(rig.commands.executed[0].idempotencyKey));
    });
  });

  group('the rules as functions', () {
    NorthstarProjectionItem item(List<Map<String, dynamic>> allocations) =>
        NorthstarProjectionItem.fromJson(_row('X', allocations));

    test('labels tell entries apart by amount, unit and ownership only', () {
      ProjectionAllocation a(Map<String, dynamic> j) =>
          ProjectionAllocation.fromJson(j);
      expect(removalEntryLabel(a(_alloc('n', amount: 2000)), viewerId: 1),
          '2000 ml · Haushalt');
      expect(removalEntryLabel(a(_alloc('n', owner: 1, amount: 500)), viewerId: 1),
          '500 ml · Ich');
      expect(removalEntryLabel(a(_alloc('n', owner: 9)), viewerId: 1),
          '1000 ml · Mitglied');
      expect(removalEntryLabel(a(_alloc('n', presence: true)), viewerId: 1),
          'fehlt · Haushalt',
          reason: 'a presence need has no purchase amount to show');
    });

    test('removalChoices: removable and distinguishable only', () {
      final r = removalChoices(
        item([
          _alloc('a', removable: true, amount: 2000),
          _alloc('b', removable: true, owner: 1, amount: 500),
          _alloc('c'),
          _alloc('d', removable: true, amount: 700),
          _alloc('e', removable: true, amount: 700),
        ]),
        viewerId: 1,
      );
      expect(r.choices.map((c) => c.allocation.needId), ['a', 'b']);
      expect(r.hiddenIndistinguishable, isTrue);
    });

    test('canRemoveRow', () {
      expect(canRemoveRow(item([_alloc('a', removable: true)])), isTrue);
      expect(canRemoveRow(item([_alloc('a')])), isFalse);
      expect(canRemoveRow(item([_alloc('a', removable: true), _alloc('b')])),
          isTrue);
      expect(canRemoveRow(item([_alloc('a'), _alloc('b')])), isFalse);
      expect(
        canRemoveRow(item([
          _alloc('a', removable: true),
          _alloc('b', removable: true),
        ])),
        isFalse,
        reason: 'identical entries: a pick would be a guess',
      );
    });

    test('the removable hint defaults to false and is read from the allocation',
        () {
      final plain = ProjectionAllocation.fromJson({
        'need_id': 'n',
        'owner_id': null,
        'amount': 1.0,
        'unit': 'g',
      });
      final flagged = ProjectionAllocation.fromJson({
        'need_id': 'n',
        'owner_id': null,
        'amount': 1.0,
        'unit': 'g',
        'removable': true,
      });
      expect(plain.removable, isFalse, reason: 'nothing is offered by default');
      expect(flagged.removable, isTrue);
    });
  });
}

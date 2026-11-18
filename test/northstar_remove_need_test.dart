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

import 'support/northstar_fixtures.dart';

/// "Entfernen" on the Northstar list: offered only on a row made of exactly ONE
/// Need the backend says the person may remove; done through the existing
/// `remove_shopping_item` command; the list is re-read afterwards and only a
/// real cancellation is ever reported as removed.
Map<String, dynamic> _row(
  String name,
  List<Map<String, dynamic>> allocations,
) => projectionItemJson(
  key: '${name.toLowerCase()}:ml',
  name: name,
  unit: 'ml',
  buy: 1000,
  packageSize: null,
  packages: null,
  allocations: allocations,
);

Map<String, dynamic> _alloc(String id, {bool removable = false}) => {
  'need_id': id,
  'owner_id': null,
  'amount': 1000.0,
  'unit': 'ml',
  'removable': removable,
};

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

Future<_Rig> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final northstar = FakeNorthstarRepository();
  final commands = FakeCommandRepository();
  late _Rig rig;
  final rows = <String, Map<String, dynamic>>{
    // a manual Need the person may remove
    'need-manual': _row('Hafermilch', [_alloc('need-manual', removable: true)]),
    // a plan-derived (or someone else's) Need: the backend says no
    'need-plan': _row('Reis', [_alloc('need-plan')]),
    // ONE row summing up two Needs, one of them manual and removable
    'need-agg-1': _row('Käse', [
      _alloc('need-agg-1', removable: true),
      _alloc('need-agg-2'),
    ]),
  };
  northstar.onFetch = (scope) async => projectionJson(
    scope: scope.wire,
    items: [
      for (final entry in rows.entries)
        if (!rig.removed.contains(entry.key)) entry.value,
    ],
  );
  final container = ProviderContainer(overrides: [
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    commandRepositoryProvider.overrideWithValue(commands),
    activeWorkspaceIdProvider.overrideWithValue('ws-1'),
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

Future<void> _confirmRemoval(WidgetTester tester, String key) async {
  await tester.tap(_remove(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('northstar-remove-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('"Entfernen" appears only on a row of exactly ONE removable Need',
      (tester) async {
    await _pump(tester);

    expect(_remove('hafermilch:ml'), findsOneWidget);
    expect(_remove('reis:ml'), findsNothing,
        reason: 'a plan-derived / foreign Need is never offered');
    expect(_remove('käse:ml'), findsNothing,
        reason: 'an aggregated row has no single entry to remove');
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

  testWidgets('confirming runs remove_shopping_item for exactly that Need and '
      'the list then no longer shows it', (tester) async {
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
    expect(rig.northstar.fetchedScopes.length, greaterThan(fetchesBefore),
        reason: 'the list is re-read from the backend');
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

  testWidgets('"already bought" and "no longer there" are told as such and '
      'the list is refreshed', (tester) async {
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
        rig.commands.executed[0].idempotencyKey,
        reason: 'the first attempt may have cancelled it: the backend replays');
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

  test('canRemoveRow: one removable Need only', () {
    NorthstarProjectionItem item(List<Map<String, dynamic>> allocations) =>
        NorthstarProjectionItem.fromJson(_row('X', allocations));
    expect(canRemoveRow(item([_alloc('a', removable: true)])), isTrue);
    expect(canRemoveRow(item([_alloc('a')])), isFalse);
    expect(
      canRemoveRow(item([_alloc('a', removable: true), _alloc('b', removable: true)])),
      isFalse,
      reason: 'even two removable Needs: no single one is picked for the person',
    );
  });
}

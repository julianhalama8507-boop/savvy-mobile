import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';

import 'support/northstar_fixtures.dart';

/// Finish finance fix: a confirmed price on a row whose food status the backend
/// does not know needs an EXPLICIT "Lebensmittel? Ja / Nein"; unknown is never
/// sent as `false`, a known-food row is never asked, and an unanswered priced
/// row only WARNS (the finish still goes through, books nothing for it).

Map<String, dynamic> _quickAdd() =>
    projectionItemJson(key: 'milch:ml', name: 'Hafermilch', buy: 2000, unit: 'ml');

Map<String, dynamic> _planner() => projectionItemJson(
  key: 'reis:g',
  name: 'Reis',
  buy: 500,
  foodClassification: 'food',
);

class _Rig {
  _Rig(this.container, this.repo);
  final ProviderContainer container;
  final FakeNorthstarRepository repo;
  NorthstarShoppingController get controller =>
      container.read(northstarShoppingControllerProvider.notifier);
}

Future<_Rig> _pump(WidgetTester tester, List<Map<String, dynamic>> rows) async {
  tester.view.physicalSize = const Size(390, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = FakeNorthstarRepository()
    ..onFetch = (scope) async => projectionJson(scope: scope.wire, items: rows);
  final container = ProviderContainer(
    overrides: [
      northstarShoppingRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: NorthstarShoppingScreen()),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _Rig(container, repo);
}

Future<void> _tick(WidgetTester tester, String name) async {
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

/// Opens the price dialog of a ticked row, types [price], optionally taps an
/// answer chip and confirms.
Future<void> _price(
  WidgetTester tester,
  String rowKey,
  String price, {
  Key? answer,
}) async {
  await tester.tap(find.byKey(Key('northstar-price-$rowKey')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('northstar-price-field')), price);
  if (answer != null) {
    await tester.tap(find.byKey(answer));
    await tester.pump();
  }
  await tester.tap(find.byKey(const Key('northstar-price-save')));
  await tester.pumpAndSettle();
}

Future<void> _finish(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('northstar-finish-button')));
  await tester.pump();
  await tester.pump();
}

const _yes = Key('northstar-food-yes');
const _no = Key('northstar-food-no');
const _warning = Key('northstar-unclassified-warning');

void main() {
  testWidgets('an unknown row asks "Lebensmittel?" with no preselection', (
    tester,
  ) async {
    await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');

    await tester.tap(find.byKey(const Key('northstar-price-milch:ml')));
    await tester.pumpAndSettle();

    expect(find.text('Lebensmittel?'), findsOneWidget);
    expect(find.textContaining('Gilt nur für diesen Einkauf'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(_yes)).selected, isFalse);
    expect(tester.widget<ChoiceChip>(find.byKey(_no)).selected, isFalse);
  });

  testWidgets('a row the backend knows as food is not asked and sends nothing', (
    tester,
  ) async {
    final rig = await _pump(tester, [_planner()]);
    await _tick(tester, 'Reis');

    await tester.tap(find.byKey(const Key('northstar-price-reis:g')));
    await tester.pumpAndSettle();
    expect(find.text('Lebensmittel?'), findsNothing);
    await tester.enterText(find.byKey(const Key('northstar-price-field')), '2,49');
    await tester.tap(find.byKey(const Key('northstar-price-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(_warning), findsNothing);
    await _finish(tester);

    final json = rig.repo.finishRequests.single.lines.single.toJson();
    expect(json['line_total'], '2.49');
    expect(json.containsKey('is_food'), isFalse, reason: 'the backend derives it');
  });

  for (final (label, answer, expected) in [
    ('Ja', _yes, true),
    ('Nein', _no, false),
  ]) {
    testWidgets('$label sends is_food $expected together with the price', (
      tester,
    ) async {
      final rig = await _pump(tester, [_quickAdd()]);
      await _tick(tester, 'Hafermilch');
      await _price(tester, 'milch:ml', '3,29', answer: answer);
      expect(find.byKey(_warning), findsNothing);
      await _finish(tester);

      final json = rig.repo.finishRequests.single.lines.single.toJson();
      expect(json['is_food'], expected);
      expect(json['line_total'], '3.29');
    });
  }

  testWidgets('no answer: is_food is OMITTED (never false), the warning shows '
      'and the finish still goes through', (tester) async {
    final rig = await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');
    await _price(tester, 'milch:ml', '3,29');

    expect(find.byKey(_warning), findsOneWidget);
    expect(
      find.textContaining('nicht als Lebensmittelausgabe erfasst'),
      findsOneWidget,
    );
    await _finish(tester);

    final json = rig.repo.finishRequests.single.lines.single.toJson();
    expect(json.containsKey('is_food'), isFalse);
    expect(json['is_food'], isNull);
    expect(json['line_total'], '3.29');
  });

  testWidgets('no confirmed price: no warning and no is_food, whatever was '
      'answered before', (tester) async {
    final rig = await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');
    final key = rig.container
        .read(northstarShoppingControllerProvider)
        .selectedKeys
        .single;
    rig.controller.setConfirmedTotal(key, 3.29, isFood: true);
    rig.controller.setConfirmedTotal(key, null, isFood: true);
    await tester.pump();

    expect(find.byKey(_warning), findsNothing);
    await _finish(tester);
    final json = rig.repo.finishRequests.single.lines.single.toJson();
    expect(json.containsKey('line_total'), isFalse);
    expect(json.containsKey('is_food'), isFalse);
  });

  testWidgets('tapping the chosen answer again clears it back to unanswered', (
    tester,
  ) async {
    final rig = await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');
    await tester.tap(find.byKey(const Key('northstar-price-milch:ml')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('northstar-price-field')), '1');
    await tester.tap(find.byKey(_yes));
    await tester.pump();
    expect(tester.widget<ChoiceChip>(find.byKey(_yes)).selected, isTrue);
    await tester.tap(find.byKey(_yes));
    await tester.pump();
    expect(tester.widget<ChoiceChip>(find.byKey(_yes)).selected, isFalse);
    await tester.tap(find.byKey(const Key('northstar-price-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(_warning), findsOneWidget);
    await _finish(tester);
    expect(
      rig.repo.finishRequests.single.lines.single.toJson().containsKey('is_food'),
      isFalse,
    );
  });

  testWidgets('the answer is remembered when the dialog is reopened', (
    tester,
  ) async {
    await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');
    await _price(tester, 'milch:ml', '3,29', answer: _no);

    await tester.tap(find.byKey(const Key('northstar-price-milch:ml')));
    await tester.pumpAndSettle();

    expect(tester.widget<ChoiceChip>(find.byKey(_no)).selected, isTrue);
    expect(tester.widget<ChoiceChip>(find.byKey(_yes)).selected, isFalse);
  });

  testWidgets('un-ticking a row drops its answer for this trip', (tester) async {
    final rig = await _pump(tester, [_quickAdd()]);
    await _tick(tester, 'Hafermilch');
    await _price(tester, 'milch:ml', '3,29', answer: _yes);
    await _tick(tester, 'Hafermilch'); // un-tick
    await _tick(tester, 'Hafermilch'); // tick again
    await _price(tester, 'milch:ml', '3,29');
    await _finish(tester);

    expect(
      rig.repo.finishRequests.single.lines.single.toJson().containsKey('is_food'),
      isFalse,
      reason: 'a new tick is a new decision; no stale answer survives',
    );
  });

  testWidgets('two unanswered rows are counted in one warning', (tester) async {
    await _pump(tester, [
      _quickAdd(),
      projectionItemJson(key: 'seife:ml', name: 'Seife', buy: 300, unit: 'ml'),
    ]);
    await _tick(tester, 'Hafermilch');
    await _tick(tester, 'Seife');
    await _price(tester, 'milch:ml', '3,29');
    await _price(tester, 'seife:ml', '1,99');

    expect(
      find.textContaining('Für 2 bepreiste Positionen'),
      findsOneWidget,
    );
  });

  group('idempotency identity', () {
    testWidgets('an identical retry after a failure reuses the key', (tester) async {
      final rig = await _pump(tester, [_quickAdd()]);
      var failNext = true;
      rig.repo.onFinish = (request) async {
        if (failNext) {
          failNext = false;
          throw const ApiException(message: 'timeout', isConnectionError: true);
        }
        return {
          'inventory_item_ids': [1],
          'fulfilments': <dynamic>[],
          'replayed': false,
        };
      };
      await _tick(tester, 'Hafermilch');
      await _price(tester, 'milch:ml', '3,29', answer: _yes);

      await _finish(tester); // fails
      await _finish(tester); // identical retry
      expect(rig.repo.finishRequests, hasLength(2));
      expect(
        rig.repo.finishRequests[1].finishKey,
        rig.repo.finishRequests[0].finishKey,
        reason: 'same basket: the backend replays instead of booking twice',
      );
    });

    testWidgets('changing the answer before the retry gives a new key', (
      tester,
    ) async {
      final rig = await _pump(tester, [_quickAdd()]);
      rig.repo.onFinish = (request) async {
        throw const ApiException(message: 'timeout', isConnectionError: true);
      };
      await _tick(tester, 'Hafermilch');
      await _price(tester, 'milch:ml', '3,29', answer: _yes);
      await _finish(tester);
      await _finish(tester);
      expect(
        rig.repo.finishRequests[1].finishKey,
        rig.repo.finishRequests[0].finishKey,
      );

      await _price(tester, 'milch:ml', '3,29', answer: _no); // yes -> no
      await _finish(tester);

      expect(rig.repo.finishRequests, hasLength(3));
      expect(
        rig.repo.finishRequests[2].finishKey,
        isNot(rig.repo.finishRequests[0].finishKey),
      );
      expect(rig.repo.finishRequests[2].lines.single.isFood, isFalse);
    });
  });

  test('the model: unknown is null, "food" is known, no value is ever false', () {
    final unknown = NorthstarProjectionItem.fromJson(_quickAdd());
    final known = NorthstarProjectionItem.fromJson(_planner());
    expect(unknown.foodClassification, isNull);
    expect(unknown.isKnownFood, isFalse);
    expect(known.isKnownFood, isTrue);
    expect(
      NorthstarFinishLine.fromProjectionItem(known, confirmedLineTotal: 1, isFood: false)
          .isFood,
      isNull,
      reason: 'a known-food row never sends an answer',
    );
    expect(
      NorthstarFinishLine.fromProjectionItem(unknown, confirmedLineTotal: null, isFood: true)
          .isFood,
      isNull,
      reason: 'no confirmed price: nothing is sent',
    );
  });
}

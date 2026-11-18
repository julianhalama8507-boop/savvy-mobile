import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/purchases/widgets/purchase_line_edit_sheet.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';

import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/northstar_fixtures.dart';

/// Purchase Capture <-> Needs (M4-lite): the "matches your list" pills of the
/// line edit sheet now come from the Northstar Needs (one Need per row) AND -
/// unchanged - from the legacy list rows; a line carries at most ONE reference.
class _LegacyList extends FakeShoppingRepository {
  _LegacyList(this.items);
  final List<ShoppingItem> items;

  @override
  Future<List<ShoppingItem>> fetchPrioritized(String workspaceId) async =>
      List.of(items);
}

ShoppingItem _legacyRow(int id, String name) => ShoppingItem.fromJson({
      'id': id,
      'workspace_id': 'ws-pills',
      'user_id': 1,
      'item_name': name,
      'category': '📦 Sonstiges',
      'amount': 1.0,
      'unit': 'Stk',
      'est_price': 1.0,
      'reason': 'manual',
      'price_per_unit': 1.0,
      'checked': false,
      'required_amount': 1.0,
    });

Map<String, dynamic> _row(
  String name, {
  List<String> needIds = const ['need-1'],
}) => projectionItemJson(
  key: '${name.toLowerCase()}:ml',
  name: name,
  buy: 2000,
  unit: 'ml',
  packageSize: null,
  packages: null,
  allocations: [
    for (final id in needIds)
      {'need_id': id, 'owner_id': null, 'amount': 2000.0 / needIds.length, 'unit': 'ml'},
  ],
);

class _Rig {
  _Rig(this.container, this.tester);
  final ProviderContainer container;
  final WidgetTester tester;

  PurchaseDraftLine get line =>
      container.read(purchaseDraftControllerProvider).draft.lines.single;
}

Future<_Rig> _open(
  WidgetTester tester, {
  List<Map<String, dynamic>> northstarItems = const [],
  List<ShoppingItem> legacyRows = const [],
  String name = 'Hafermilch',
}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final northstar = FakeNorthstarRepository()
    ..onFetch = (scope) async =>
        projectionJson(scope: scope.wire, items: northstarItems);
  final container = ProviderContainer(overrides: [
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    shoppingRepositoryProvider.overrideWithValue(_LegacyList(legacyRows)),
    activeUserIdProvider.overrideWithValue(1),
    activeWorkspaceIdProvider.overrideWithValue('ws-pills'),
    householdSnapshotProvider.overrideWithValue(
      Household.soloFallback('ws-pills', 1),
    ),
  ]);
  addTearDown(container.dispose);
  container.listen(purchaseDraftControllerProvider, (_, _) {});
  container
      .read(purchaseDraftControllerProvider.notifier)
      .addManualLine(itemName: name, amount: 2, unit: 'l');
  final line = container.read(purchaseDraftControllerProvider).draft.lines.single;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showEditLineSheet(context, line),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return _Rig(container, tester);
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Speichern'));
  await tester.pumpAndSettle();
}

const _title = 'PASST ZU DEINER EINKAUFSLISTE';

void main() {
  testWidgets('a Northstar row made of ONE Need is offered and its need_id is '
      'what the line carries', (tester) async {
    final rig = await _open(tester, northstarItems: [_row('Hafermilch')]);
    expect(find.text(_title), findsOneWidget);

    await tester.tap(find.text('Hafermilch').last);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Dieser Eintrag wird beim Bestätigen abgehakt, soweit die Menge reicht.',
      ),
      findsOneWidget,
    );
    await _save(tester);

    expect(rig.line.fulfillsShoppingNeedId, 'need-1');
    expect(rig.line.fulfillsShoppingListItemId, isNull);
    final json = rig.line.toConfirmedLineJson();
    expect(json['fulfills_shopping_need_id'], 'need-1');
    expect(json.containsKey('fulfills_shopping_list_item_id'), isFalse);
  });

  testWidgets('an AGGREGATED row (several Needs of one product) is never '
      'attached to one of them', (tester) async {
    await _open(
      tester,
      northstarItems: [_row('Hafermilch', needIds: ['need-1', 'need-2'])],
    );

    expect(find.text(_title), findsNothing,
        reason: 'no single Need can be picked for the person');
  });

  testWidgets('legacy list rows are still offered - and not hidden because a '
      'Need has the same name', (tester) async {
    await _open(
      tester,
      northstarItems: [_row('Hafermilch')],
      legacyRows: [_legacyRow(7, 'Hafermilch')],
    );

    expect(find.text('Hafermilch'), findsNWidgets(3),
        reason: 'the name field plus one legacy pill plus one Need pill');
  });

  testWidgets('a legacy row alone behaves exactly as before', (tester) async {
    final rig = await _open(tester, legacyRows: [_legacyRow(7, 'Hafermilch')]);
    expect(find.text(_title), findsOneWidget);

    await tester.tap(find.text('Hafermilch').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Dieser Listeneintrag wird beim Bestätigen als erledigt markiert.'),
      findsOneWidget,
    );
    await _save(tester);

    expect(rig.line.fulfillsShoppingListItemId, 7);
    expect(rig.line.fulfillsShoppingNeedId, isNull);
    final json = rig.line.toConfirmedLineJson();
    expect(json['fulfills_shopping_list_item_id'], 7);
    expect(json.containsKey('fulfills_shopping_need_id'), isFalse);
  });

  testWidgets('one reference per line: picking the other kind replaces the '
      'first', (tester) async {
    final rig = await _open(
      tester,
      northstarItems: [_row('Hafermilch')],
      legacyRows: [_legacyRow(7, 'Hafermilch')],
    );
    final pills = find.text('Hafermilch');
    // order inside the Wrap: legacy pill first, then the Need pill
    await tester.tap(pills.at(1)); // legacy
    await tester.pumpAndSettle();
    await tester.tap(pills.at(2)); // Need
    await tester.pumpAndSettle();
    await _save(tester);

    expect(rig.line.fulfillsShoppingNeedId, 'need-1');
    expect(rig.line.fulfillsShoppingListItemId, isNull);
  });

  testWidgets('tapping the selected pill again clears the reference',
      (tester) async {
    final rig = await _open(tester, northstarItems: [_row('Hafermilch')]);

    await tester.tap(find.text('Hafermilch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hafermilch').last);
    await tester.pumpAndSettle();
    await _save(tester);

    expect(rig.line.fulfillsShoppingNeedId, isNull);
  });

  testWidgets('a row of another product is not offered', (tester) async {
    await _open(tester, northstarItems: [_row('Reis')]);

    expect(find.text(_title), findsNothing);
  });

  test('the Need id is part of the request only when it is set, and clears',
      () {
    const plain = PurchaseDraftLine(
      id: 'l',
      source: PurchaseLineSource.manual,
      itemName: 'Milch',
      amount: 1,
      unit: 'l',
    );
    expect(plain.toConfirmedLineJson().containsKey('fulfills_shopping_need_id'),
        isFalse);
    final linked = plain.copyWith(fulfillsShoppingNeedId: 'n-1');
    expect(linked.toConfirmedLineJson()['fulfills_shopping_need_id'], 'n-1');
    expect(
      linked
          .copyWith(clearFulfillsShoppingNeedId: true)
          .fulfillsShoppingNeedId,
      isNull,
    );
  });

  test('the projection model reads price_source (an estimate label only)', () {
    final item = NorthstarProjectionItem.fromJson({
      ...projectionItemJson(totalPrice: 3.5),
      'price_source': 'user_estimate',
    });
    expect(item.priceSource, 'user_estimate');
    expect(NorthstarProjectionItem.fromJson(projectionItemJson()).priceSource,
        isNull);
  });
}

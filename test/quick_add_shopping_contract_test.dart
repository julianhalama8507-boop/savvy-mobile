import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/quick_add/quick_add_sheet.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';
import 'support/northstar_fixtures.dart' show FakeNorthstarRepository;

/// Quick Add -> shopping list (Sprint M1 fix): the entry becomes ONE
/// household-owned Need on the list the Northstar surface shows
/// (`POST /shopping/{ws}/needs`), the optional estimate is kept, a retry of the
/// same entry reuses its idempotency key, and the Shopping world opens on
/// "Haushalt". The legacy list row (`POST /shopping/{ws}`) is no longer written.
class _LegacyRepositoryMustStayUntouched extends FakeShoppingRepository {
  int addItemCalls = 0;

  @override
  Future<ShoppingItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    required double amount,
    required String unit,
    required double estPrice,
    ItemOwnership ownership = const ItemOwnership(),
  }) async {
    addItemCalls++;
    return super.addItem(
      workspaceId,
      itemName: itemName,
      category: category,
      amount: amount,
      unit: unit,
      estPrice: estPrice,
      ownership: ownership,
    );
  }
}

class _SilentInventoryRepository extends Fake implements InventoryRepository {}

class _SilentFinanceRepository extends Fake implements FinanceRepository {}

class _SilentHouseholdRepository extends Fake implements HouseholdRepository {}

class _Rig {
  _Rig(this.container, this.northstar, this.legacy, this.today);
  final ProviderContainer container;
  final FakeNorthstarRepository northstar;
  final _LegacyRepositoryMustStayUntouched legacy;
  final FakeTodayRepository today;
}

Future<_Rig> _openSheet(
  WidgetTester tester, {
  bool residentNorthstar = false,
  bool residentToday = false,
}) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final northstar = FakeNorthstarRepository();
  final legacy = _LegacyRepositoryMustStayUntouched();
  final today = FakeTodayRepository();
  final container = ProviderContainer(overrides: [
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    shoppingRepositoryProvider.overrideWithValue(legacy),
    todayRepositoryProvider.overrideWithValue(today),
    inventoryRepositoryProvider.overrideWithValue(_SilentInventoryRepository()),
    financeRepositoryProvider.overrideWithValue(_SilentFinanceRepository()),
    householdRepositoryProvider.overrideWithValue(_SilentHouseholdRepository()),
    activeWorkspaceIdProvider.overrideWithValue('ws-quick'),
    activeUserIdProvider.overrideWithValue(1),
    householdSnapshotProvider.overrideWithValue(
      Household.soloFallback('ws-quick', 1),
    ),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
  ]);
  addTearDown(container.dispose);
  if (residentNorthstar) {
    container.listen(northstarShoppingControllerProvider, (_, _) {});
    await tester.pump(); // testWidgets runs in fake async: a bare Future.delayed would never complete
  }
  if (residentToday) {
    container.listen(todayControllerProvider, (_, _) {});
    await container.read(todayControllerProvider.future);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showQuickAddSheet(
                context,
                initialTarget: QuickAddTarget.shoppingList,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return _Rig(container, northstar, legacy, today);
}

Future<void> _fill(
  WidgetTester tester, {
  String name = 'Hafermilch',
  String amount = '2',
  String price = '3,5',
}) async {
  final fields = find.byType(TextField);
  await tester.enterText(fields.at(0), name);
  await tester.enterText(fields.at(1), amount);
  await tester.enterText(fields.at(2), price);
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Artikel speichern'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('creates ONE household Need with the person\'s own amount and '
      'estimate - and never writes the legacy list row', (tester) async {
    final rig = await _openSheet(tester);

    await _fill(tester);
    await _save(tester);

    expect(rig.northstar.manualNeedRequests, hasLength(1));
    final request = rig.northstar.manualNeedRequests.single;
    expect(request['workspaceId'], 'ws-quick');
    expect(request['itemName'], 'Hafermilch');
    expect(request['amount'], 2.0);
    expect(request['estimatedTotalPrice'], 3.5);
    expect((request['idempotencyKey'] as String).isNotEmpty, isTrue);
    expect(
      request.keys,
      isNot(containsAll(['ownerId', 'visibilityTag'])),
      reason: 'the endpoint is household-owned by definition: no owner or '
          'visibility is sent',
    );
    expect(rig.legacy.addItemCalls, 0);
    expect(find.text('„Hafermilch“ auf der Einkaufsliste.'), findsOneWidget);
  });

  testWidgets('the price is optional: empty sends none, an empty amount is 1',
      (tester) async {
    final rig = await _openSheet(tester);

    await _fill(tester, amount: '', price: '');
    await _save(tester);

    final request = rig.northstar.manualNeedRequests.single;
    expect(request['estimatedTotalPrice'], isNull);
    expect(request['amount'], 1.0);
  });

  testWidgets('validation: an empty name or a negative price is refused '
      'before anything is sent', (tester) async {
    final rig = await _openSheet(tester);

    await _save(tester);
    expect(find.text('Bitte gib dem Artikel einen Namen.'), findsOneWidget);
    await _fill(tester, price: '-1');
    await _save(tester);
    expect(find.text('Der Preis darf nicht negativ sein.'), findsOneWidget);

    expect(rig.northstar.manualNeedRequests, isEmpty);
  });

  testWidgets('a retry after a timeout reuses the SAME idempotency key; a '
      'changed entry gets a new one', (tester) async {
    final rig = await _openSheet(tester);
    var failNext = true;
    rig.northstar.onCreateManualNeed = (request) async {
      if (failNext) {
        failNext = false;
        throw const ApiException(message: 'timeout', isConnectionError: true);
      }
      return {
        'id': 'need-1',
        'product_key': 'milch',
        'display_name': request['itemName'],
        'amount': request['amount'],
        'unit': request['unit'],
        'owner_id': null,
        'visibility_tag': 'household',
        'estimated_total_price': request['estimatedTotalPrice'],
        'replayed': true,
      };
    };

    await _fill(tester);
    await _save(tester);
    expect(rig.northstar.manualNeedRequests, hasLength(1));
    expect(
      find.byType(QuickAddSheet),
      findsOneWidget,
      reason: 'a failed save keeps the sheet open with the entry',
    );
    await _save(tester); // the person taps save again

    expect(rig.northstar.manualNeedRequests, hasLength(2));
    expect(
      rig.northstar.manualNeedRequests[1]['idempotencyKey'],
      rig.northstar.manualNeedRequests[0]['idempotencyKey'],
      reason: 'the first attempt may have created the Need: same key, so the '
          'backend replays it instead of creating a second one',
    );
    expect(find.byType(QuickAddSheet), findsNothing);
  });

  testWidgets('a changed entry after a failure is a different request',
      (tester) async {
    final rig = await _openSheet(tester);
    var failNext = true;
    rig.northstar.onCreateManualNeed = (request) async {
      if (failNext) {
        failNext = false;
        throw const ApiException(message: 'timeout', isConnectionError: true);
      }
      return {
        'id': 'need-2',
        'product_key': 'milch',
        'display_name': request['itemName'],
        'amount': request['amount'],
        'unit': request['unit'],
        'owner_id': null,
        'visibility_tag': 'household',
        'estimated_total_price': null,
        'replayed': false,
      };
    };

    await _fill(tester, amount: '2');
    await _save(tester);
    await _fill(tester, amount: '3');
    await _save(tester);

    expect(
      rig.northstar.manualNeedRequests[1]['idempotencyKey'],
      isNot(rig.northstar.manualNeedRequests[0]['idempotencyKey']),
    );
  });

  testWidgets('success: the Shopping world opens and the next list starts on '
      '"Haushalt" when it is not resident', (tester) async {
    final rig = await _openSheet(tester);
    expect(rig.container.read(selectedTabProvider), SavvyTab.dashboard);

    await _fill(tester);
    await _save(tester);

    expect(rig.container.read(selectedTabProvider), SavvyTab.shopping);
    expect(
      rig.container.read(northstarPendingScopeProvider),
      NorthstarShoppingScope.household,
    );
    // The controller that opens next honours it exactly once.
    final state = rig.container.read(northstarShoppingControllerProvider);
    expect(state.scope, NorthstarShoppingScope.household);
    await tester.pump();
    await tester.pump();
    expect(rig.container.read(northstarPendingScopeProvider), isNull);
    expect(rig.northstar.fetchedScopes, contains(NorthstarShoppingScope.household));
  });

  testWidgets('success: a resident list is switched to "Haushalt" and '
      'reloaded; Today is refreshed', (tester) async {
    final rig = await _openSheet(
      tester,
      residentNorthstar: true,
      residentToday: true,
    );
    expect(
      rig.container.read(northstarShoppingControllerProvider).scope,
      NorthstarShoppingScope.personal,
    );
    final todayBefore = rig.today.fetchCount;
    rig.northstar.fetchedScopes.clear();

    await _fill(tester);
    await _save(tester);
    await tester.pump();

    expect(
      rig.container.read(northstarShoppingControllerProvider).scope,
      NorthstarShoppingScope.household,
    );
    expect(rig.northstar.fetchedScopes, contains(NorthstarShoppingScope.household));
    expect(rig.today.fetchCount, greaterThan(todayBefore));
    expect(rig.container.read(selectedTabProvider), SavvyTab.shopping);
  });

  testWidgets('a failed save does not move the Shopping world or the scope',
      (tester) async {
    final rig = await _openSheet(tester);
    rig.northstar.onCreateManualNeed = (_) async =>
        throw const ApiException(message: 'Server nicht erreichbar');

    await _fill(tester);
    await _save(tester);

    expect(rig.container.read(selectedTabProvider), SavvyTab.dashboard);
    expect(rig.container.read(northstarPendingScopeProvider), isNull);
    expect(find.text('Server nicht erreichbar'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/quick_add/quick_add_sheet.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';
import 'support/northstar_fixtures.dart' show FakeNorthstarRepository;

/// Quick Add: the category pills only exist for the pantry target. A shopping
/// list Need carries no category, so the pills would be a control without
/// effect there. Switching between the targets must not lose the form data.
class _RecordingInventory extends Fake implements InventoryRepository {
  final List<Map<String, Object?>> added = [];

  @override
  Future<InventoryItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    DateTime? expirationDate,
    required double amount,
    required String unit,
    double? pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation? location,
    bool? isMealPrep,
    String source = 'manual',
  }) async {
    added.add({
      'itemName': itemName,
      'category': category,
      'amount': amount,
      'unit': unit,
      'pricePerUnit': pricePerUnit,
    });
    // Stop here: only the request is of interest, not the optimistic refresh.
    throw const ApiException(message: 'recorded');
  }
}

class _SilentFinanceRepository extends Fake implements FinanceRepository {}

class _SilentHouseholdRepository extends Fake implements HouseholdRepository {}

class _Rig {
  _Rig(this.northstar, this.inventory);
  final FakeNorthstarRepository northstar;
  final _RecordingInventory inventory;
}

Future<_Rig> _open(WidgetTester tester, QuickAddTarget target) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final northstar = FakeNorthstarRepository();
  final inventory = _RecordingInventory();
  final container = ProviderContainer(overrides: [
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    shoppingRepositoryProvider.overrideWithValue(FakeShoppingRepository()),
    todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
    inventoryRepositoryProvider.overrideWithValue(inventory),
    financeRepositoryProvider.overrideWithValue(_SilentFinanceRepository()),
    householdRepositoryProvider.overrideWithValue(_SilentHouseholdRepository()),
    activeWorkspaceIdProvider.overrideWithValue('ws-pills'),
    activeUserIdProvider.overrideWithValue(1),
    householdSnapshotProvider.overrideWithValue(
      Household.soloFallback('ws-pills', 1),
    ),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showQuickAddSheet(context, initialTarget: target),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return _Rig(northstar, inventory);
}

Future<void> _switchTo(WidgetTester tester, QuickAddTarget target) async {
  await tester.tap(find.text(target.label));
  await tester.pumpAndSettle();
}

void _expectPills({required bool visible}) {
  expect(find.text('KATEGORIE'), visible ? findsOneWidget : findsNothing);
  for (final category in quickAddCategories) {
    expect(find.text(category), visible ? findsOneWidget : findsNothing,
        reason: category);
  }
}

void main() {
  testWidgets('shopping list target: no category pills, no category label',
      (tester) async {
    await _open(tester, QuickAddTarget.shoppingList);

    _expectPills(visible: false);
    // The other fields stay: name, amount, unit, estimated price.
    expect(find.text('MENGE'), findsOneWidget);
    expect(find.text('EINHEIT'), findsOneWidget);
    expect(find.text('GESCHÄTZTER PREIS (€)'), findsOneWidget);
    expect(find.text('MINDESTHALTBAR BIS'), findsNothing);
  });

  testWidgets('pantry target: every category pill and the expiry date stay',
      (tester) async {
    await _open(tester, QuickAddTarget.inventory);

    _expectPills(visible: true);
    expect(find.text('MINDESTHALTBAR BIS'), findsOneWidget);
    expect(find.text('PREIS / WARENWERT (€)'), findsOneWidget);
  });

  testWidgets('switching the target shows and hides the pills', (tester) async {
    await _open(tester, QuickAddTarget.inventory);
    _expectPills(visible: true);

    await _switchTo(tester, QuickAddTarget.shoppingList);
    _expectPills(visible: false);

    await _switchTo(tester, QuickAddTarget.inventory);
    _expectPills(visible: true);
  });

  testWidgets('the form data survives switching the target and back',
      (tester) async {
    await _open(tester, QuickAddTarget.inventory);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Hafermilch');
    await tester.enterText(fields.at(1), '3');
    await tester.enterText(fields.at(2), '4,5');

    await _switchTo(tester, QuickAddTarget.shoppingList);
    await _switchTo(tester, QuickAddTarget.inventory);

    expect(tester.widget<TextField>(fields.at(0)).controller!.text, 'Hafermilch');
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, '3');
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, '4,5');
  });

  testWidgets('pantry: a chosen category is still sent, also after a round trip '
      'through the shopping list target', (tester) async {
    final rig = await _open(tester, QuickAddTarget.inventory);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Joghurt');
    await tester.enterText(fields.at(1), '2');
    await tester.enterText(fields.at(2), '3');
    await tester.tap(find.text('Kühlregal'));
    await tester.pumpAndSettle();

    await _switchTo(tester, QuickAddTarget.shoppingList);
    await _switchTo(tester, QuickAddTarget.inventory);
    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();

    expect(rig.inventory.added, hasLength(1));
    expect(rig.inventory.added.single['category'], 'Kühlregal',
        reason: 'the pantry category (and with it the storage location) is unchanged');
    expect(rig.inventory.added.single['itemName'], 'Joghurt');
    expect(rig.northstar.manualNeedRequests, isEmpty);
  });

  testWidgets('shopping list: the request carries no category, whatever the '
      'pill was before', (tester) async {
    final rig = await _open(tester, QuickAddTarget.inventory);
    await tester.tap(find.text('Haushalt'));
    await tester.pumpAndSettle();
    await _switchTo(tester, QuickAddTarget.shoppingList);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Spülmittel');
    await tester.enterText(fields.at(1), '1');
    await tester.enterText(fields.at(2), '');

    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();

    expect(rig.northstar.manualNeedRequests, hasLength(1));
    expect(rig.northstar.manualNeedRequests.single.keys,
        isNot(contains('category')));
    expect(rig.inventory.added, isEmpty);
  });
}

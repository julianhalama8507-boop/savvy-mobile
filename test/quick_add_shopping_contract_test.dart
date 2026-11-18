import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/quick_add/quick_add_sheet.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';

/// Quick Add -> shopping list: the behaviour any future change of its backing
/// data path has to PRESERVE (Sprint 3B-1 decision proposal): the item is
/// household-owned and household-visible, the price is optional, and the amount
/// and unit are the person's own.
///
/// This pins today's WIRE CONTRACT only. It is NOT a statement that the
/// destination is right: the legacy list this writes to is not what the
/// Northstar surface shows - see `backend/tests/test_shopping_truth_known_gaps.py`
/// (`test_a_quick_added_item_appears_on_the_northstar_surface`, xfail).
class _RecordingShoppingRepository extends FakeShoppingRepository {
  final List<Map<String, dynamic>> added = [];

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
    added.add({
      'workspaceId': workspaceId,
      'itemName': itemName,
      'category': category,
      'amount': amount,
      'unit': unit,
      'estPrice': estPrice,
      'ownershipJson': ownership.toRequestJson(),
    });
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

Future<_RecordingShoppingRepository> _openSheet(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = _RecordingShoppingRepository();
  final container = ProviderContainer(overrides: [
    shoppingRepositoryProvider.overrideWithValue(repo),
    todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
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
  return repo;
}

void main() {
  testWidgets('shopping target: household-owned, with the person\'s own amount '
      'and price', (tester) async {
    final repo = await _openSheet(tester);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Hafermilch');
    await tester.enterText(fields.at(1), '2');
    await tester.enterText(fields.at(2), '3,5');
    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();

    expect(repo.added, hasLength(1));
    final call = repo.added.single;
    expect(call['workspaceId'], 'ws-quick');
    expect(call['itemName'], 'Hafermilch');
    expect(call['amount'], 2.0);
    expect(call['estPrice'], 3.5);
    expect(call['ownershipJson'], {
      'household_owned': true,
      'visibility_tag': 'household',
    }, reason: 'Quick Add has always created HOUSEHOLD-owned, '
        'household-visible entries; a migration must not silently change that');
    expect(find.text('„Hafermilch“ auf der Einkaufsliste.'), findsOneWidget);
  });

  testWidgets('the price is optional: empty means 0, never an error',
      (tester) async {
    final repo = await _openSheet(tester);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Hafermilch');
    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();

    expect(repo.added, hasLength(1));
    expect(repo.added.single['estPrice'], 0.0);
    expect(repo.added.single['amount'], 1.0,
        reason: 'an empty amount falls back to 1, as it always did');
  });

  testWidgets('validation: an empty name or a negative price is refused '
      'before anything is sent', (tester) async {
    final repo = await _openSheet(tester);

    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte gib dem Artikel einen Namen.'), findsOneWidget);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Hafermilch');
    await tester.enterText(fields.at(2), '-1');
    await tester.tap(find.text('Artikel speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Der Preis darf nicht negativ sein.'), findsOneWidget);
    expect(repo.added, isEmpty);
  });
}

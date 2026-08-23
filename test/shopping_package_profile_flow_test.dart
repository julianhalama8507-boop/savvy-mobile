import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/widgets/shopping_item_edit_sheet.dart';

/// SPEC-013 follow-up: the reachable package-confirmation flow in the
/// actual Shopping edit sheet — no separate settings screen, package
/// confirmation is a distinct action from editing the buy amount.
class FakeShoppingRepository implements ShoppingRepository {
  final List<Map<String, dynamic>> confirmCalls = [];
  final List<int> resetCalls = [];
  ShoppingItem? nextConfirmResult;

  @override
  Future<List<ShoppingItem>> fetchList(String workspaceId, {String? ownerFilter}) async => [];

  @override
  Future<List<ShoppingItem>> fetchPrioritized(String workspaceId) async => [];

  @override
  Future<ShoppingPlanSummary> fetchPlan(String workspaceId, {int days = 7}) async =>
      ShoppingPlanSummary.fromJson(const {});

  @override
  Future<GenerateListResult> applyPlan(String workspaceId, {int days = 7}) async =>
      GenerateListResult.fromJson(const {});

  @override
  Future<ShoppingItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    required double amount,
    required String unit,
    required double estPrice,
    ItemOwnership ownership = const ItemOwnership(),
  }) async =>
      _dummyItem();

  @override
  Future<ShoppingItem> updateItem(
          String workspaceId, int listId, Map<String, dynamic> changes) async =>
      _dummyItem();

  @override
  Future<void> deleteItem(String workspaceId, int listId) async {}

  @override
  Future<ShoppingItem> setChecked(String workspaceId, int listId, bool checked) async =>
      _dummyItem();

  @override
  Future<TransferResult> transferOneToFridge(String workspaceId, int listId) async =>
      TransferResult.fromJson(const {});

  @override
  Future<TransferResult> transferCheckedToFridge(String workspaceId) async =>
      TransferResult.fromJson(const {});

  @override
  Future<ShoppingItem> resetProcurement(String workspaceId, int listId) async {
    resetCalls.add(listId);
    return _dummyItem();
  }

  @override
  Future<ShoppingItem> confirmPackageProfile(
    String workspaceId,
    int listId, {
    required double packageSize,
    required String packageUnit,
  }) async {
    confirmCalls.add({
      'workspaceId': workspaceId,
      'listId': listId,
      'packageSize': packageSize,
      'packageUnit': packageUnit,
    });
    return nextConfirmResult ?? _dummyItem();
  }

  ShoppingItem _dummyItem() => ShoppingItem.fromJson(const {
        'id': 999,
        'workspace_id': 'ws-1',
        'user_id': 1,
        'item_name': 'Dummy',
        'category': '📦 Sonstiges',
        'amount': 1.0,
        'unit': 'Stk',
        'est_price': 1.0,
        'reason': 'manual',
        'price_per_unit': 1.0,
        'checked': false,
        'required_amount': 1.0,
      });
}

ShoppingItem _autoItem({
  double requiredAmount = 750,
  double amount = 750,
  String unit = 'g',
  double? packageSize,
  String? packageUnit,
  int? packagesToBuy,
  String procurementMode = 'automatic',
}) =>
    ShoppingItem.fromJson({
      'id': 42,
      'workspace_id': 'ws-1',
      'user_id': 1,
      'item_name': 'Nudeln',
      'category': '🍞 Vorrat',
      'amount': amount,
      'unit': unit,
      'est_price': 2.5,
      'reason': 'Rezept: Bolognese',
      'price_per_unit': 0.0025,
      'checked': false,
      'required_amount': requiredAmount,
      'package_size': packageSize,
      'package_unit': packageUnit,
      'packages_to_buy': packagesToBuy,
      'procurement_mode': procurementMode,
    });

Future<FakeShoppingRepository> pumpEditSheet(
  WidgetTester tester,
  ShoppingItem item, {
  ValueChanged<ShoppingItemDraft?>? onResult,
}) async {
  final fakeRepo = FakeShoppingRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        shoppingRepositoryProvider.overrideWithValue(fakeRepo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        activeUserIdProvider.overrideWithValue(1),
        householdSnapshotProvider.overrideWithValue(
          Household.soloFallback('ws-1', 1),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final draft = await showShoppingItemEditSheet(context, item);
                onResult?.call(draft);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return fakeRepo;
}

void main() {
  testWidgets('unknown-package state shows "Packungsgröße unbekannt" and Bestätigen',
      (tester) async {
    await pumpEditSheet(tester, _autoItem());

    expect(find.text('Benötigt: 750 g'), findsOneWidget);
    expect(find.text('Packungsgröße unbekannt'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Bestätigen'), findsOneWidget);
    // SPEC-017A: no package known means no surplus is ever implied.
    expect(find.textContaining('bleiben übrig'), findsNothing);
  });

  testWidgets('known package renders the package-aware recommendation and its surplus',
      (tester) async {
    await pumpEditSheet(
      tester,
      _autoItem(amount: 1000, packageSize: 500, packageUnit: 'g', packagesToBuy: 2),
    );

    expect(find.text('Benötigt: 750 g'), findsOneWidget);
    expect(find.text('2 × 500 g · Kaufen: 1000 g'), findsOneWidget);
    // SPEC-017A: 1000 g bought - 750 g needed = 250 g leftover, named
    // honestly (never "reserve"/"Puffer"/"Sicherheitsbestand").
    expect(find.text('Davon bleiben 250 g übrig'), findsOneWidget);
    // The same control now offers to CHANGE the existing profile.
    expect(find.widgetWithText(FilledButton, 'Ändern'), findsOneWidget);
  });

  testWidgets('an exact package match shows no zero-leftover copy', (tester) async {
    await pumpEditSheet(
      tester,
      _autoItem(
        requiredAmount: 500,
        amount: 500,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 1,
      ),
    );

    expect(find.text('Benötigt: 500 g'), findsOneWidget);
    expect(find.text('1 × 500 g · Kaufen: 500 g'), findsOneWidget);
    expect(find.textContaining('bleiben übrig'), findsNothing);
  });

  testWidgets('entering a package size confirms it and closes the sheet',
      (tester) async {
    ShoppingItemDraft? result;
    final fakeRepo = await pumpEditSheet(
      tester,
      _autoItem(),
      onResult: (d) => result = d,
    );

    await tester.enterText(find.widgetWithText(TextField, 'Packungsgröße'), '500');
    await tester.tap(find.widgetWithText(FilledButton, 'Bestätigen'));
    await tester.pumpAndSettle();

    expect(fakeRepo.confirmCalls, hasLength(1));
    expect(fakeRepo.confirmCalls.single['listId'], 42);
    expect(fakeRepo.confirmCalls.single['packageSize'], 500.0);
    expect(fakeRepo.confirmCalls.single['packageUnit'], 'g');
    // Confirming closes the sheet without a separate PATCH draft — the
    // repository call above is the only side effect.
    expect(result, isNull);
    expect(find.text('Eintrag bearbeiten'), findsNothing);
  });

  testWidgets('editing the purchase amount never calls package confirmation',
      (tester) async {
    ShoppingItemDraft? result;
    final fakeRepo = await pumpEditSheet(
      tester,
      _autoItem(amount: 1000, packageSize: 500, packageUnit: 'g', packagesToBuy: 2),
      onResult: (d) => result = d,
    );

    await tester.enterText(find.widgetWithText(TextField, 'Menge'), '750');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    expect(fakeRepo.confirmCalls, isEmpty);
    expect(result, isNotNull);
    expect(result!.amount, 750.0);
  });

  testWidgets('a manual override row still shows the reset action',
      (tester) async {
    await pumpEditSheet(
      tester,
      _autoItem(
        amount: 750, packageSize: 500, packageUnit: 'g', packagesToBuy: 2,
        procurementMode: 'override',
      ),
    );

    expect(find.text('Menge manuell angepasst'), findsOneWidget);
    expect(find.text('Menge automatisch neu berechnen'), findsOneWidget);
  });
}

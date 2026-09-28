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
  final List<Map<String, dynamic>> reserveUpsertCalls = [];
  final List<int> reserveDeleteCalls = [];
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

  @override
  Future<List<ReserveProfile>> fetchReserveProfiles(String workspaceId) async => [];

  @override
  Future<ReserveProfile> upsertReserveProfile(
    String workspaceId, {
    required String productKey,
    required String dimension,
    required double reserveAmount,
    required String displayName,
  }) async {
    reserveUpsertCalls.add({
      'workspaceId': workspaceId,
      'productKey': productKey,
      'dimension': dimension,
      'reserveAmount': reserveAmount,
      'displayName': displayName,
    });
    return ReserveProfile(
      id: 1, workspaceId: workspaceId, productKey: productKey,
      dimension: dimension, reserveAmount: reserveAmount, displayName: displayName,
    );
  }

  @override
  Future<void> deleteReserveProfile(String workspaceId, int profileId) async {
    reserveDeleteCalls.add(profileId);
  }

  @override
  Future<ProductLookup> lookupProduct(String workspaceId, String query) async =>
      throw UnimplementedError();

  @override
  Future<BarcodePurchaseResult> barcodePurchase(
    String workspaceId, {
    required String idempotencyKey,
    required String itemName,
    required double amount,
    required String unit,
    required double estPrice,
    String? barcode,
    ItemOwnership ownership = const ItemOwnership(),
  }) async =>
      const BarcodePurchaseResult(
        transferred: 1, assetCost: 0, inventoryItemId: 1, replayed: false,
      );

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
  double reserveRequiredAmount = 0.0,
  double? reserveTarget,
  int? reserveProfileId,
  String productKey = 'nudeln',
  String dimension = 'mass',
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
      'reserve_required_amount': reserveRequiredAmount,
      'reserve_target': reserveTarget,
      'reserve_profile_id': reserveProfileId,
      'product_key': productKey,
      'dimension': dimension,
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
    // SPEC-017B added a second "Speichern" (the Mindestbestand section),
    // and the extra section pushed the sheet's own submit button below the
    // test viewport inside its SingleChildScrollView — scroll it into view
    // before tapping the LAST (final submit) match.
    final submitButton = find.text('Speichern').last;
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(submitButton);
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

  group('SPEC-017B — Mindestbestand section', () {
    testWidgets('no reserve configured shows the empty state and no Entfernen',
        (tester) async {
      await pumpEditSheet(tester, _autoItem());

      expect(find.text('Mindestbestand'), findsOneWidget);
      expect(find.text('POLAWARE kauft standardmäßig nur, was für Pläne fehlt.'),
          findsOneWidget);
      expect(find.text('Mindestbestand entfernen'), findsNothing);
    });

    testWidgets('a configured reserve target is shown and distinct from package surplus',
        (tester) async {
      // Backend Case B: gap 300 persisted verbatim (never the reduced
      // "extra procurement" figure) -> incidental surplus 1000-400-300=300.
      await pumpEditSheet(
        tester,
        _autoItem(
          requiredAmount: 400, amount: 1000, packageSize: 500, packageUnit: 'g',
          packagesToBuy: 2, reserveRequiredAmount: 300, reserveTarget: 300,
          reserveProfileId: 7,
        ),
      );

      expect(find.text('Du möchtest 300 g zusätzlich zuhause haben.'), findsOneWidget);
      // Intentional reserve contribution and incidental surplus must be two
      // distinct lines with distinct copy — never merged.
      expect(find.text('Davon 300 g für Mindestbestand'), findsOneWidget);
      expect(find.text('Davon bleiben 300 g übrig'), findsOneWidget);
      expect(find.text('Mindestbestand entfernen'), findsOneWidget);
    });

    testWidgets('saving a reserve amount calls upsertReserveProfile with product identity',
        (tester) async {
      final fakeRepo = await pumpEditSheet(tester, _autoItem());

      await tester.enterText(find.widgetWithText(TextField, 'Menge (g)'), '500');
      // Two "Speichern" buttons exist (reserve section + final submit) — the
      // reserve section's is the FIRST one in the sheet's layout.
      await tester.tap(find.widgetWithText(FilledButton, 'Speichern').first);
      await tester.pumpAndSettle();

      expect(fakeRepo.reserveUpsertCalls, hasLength(1));
      expect(fakeRepo.reserveUpsertCalls.single['productKey'], 'nudeln');
      expect(fakeRepo.reserveUpsertCalls.single['dimension'], 'mass');
      expect(fakeRepo.reserveUpsertCalls.single['reserveAmount'], 500.0);
    });

    testWidgets('removing an existing reserve calls deleteReserveProfile with its id',
        (tester) async {
      final fakeRepo = await pumpEditSheet(
        tester,
        _autoItem(reserveTarget: 300, reserveProfileId: 7),
      );

      await tester.tap(find.text('Mindestbestand entfernen'));
      await tester.pumpAndSettle();

      expect(fakeRepo.reserveDeleteCalls, [7]);
    });
  });
}

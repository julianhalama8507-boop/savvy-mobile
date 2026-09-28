import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/purchases/widgets/purchase_capture_screen.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/reserve_profiles_screen.dart';
import 'package:savvy/features/shopping/shopping_screen.dart';
import 'package:savvy/features/shopping/state/reserve_profiles_controller.dart';
import 'package:savvy/features/shopping/widgets/reserve_profile_section.dart';

/// SPEC-017C: focused tests for the reserve-management screen — list,
/// empty state, canonical-unit copy, edit/delete flows through the shared
/// SPEC-017B mutation path, workspace-switch isolation, and the Shopping
/// AppBar overflow-menu entry point.
class FakeShoppingRepository implements ShoppingRepository {
  FakeShoppingRepository({Map<String, List<ReserveProfile>>? byWorkspace})
      : _byWorkspace = byWorkspace ?? {};

  final Map<String, List<ReserveProfile>> _byWorkspace;
  final List<Map<String, dynamic>> upsertCalls = [];
  final List<Map<String, dynamic>> deleteCalls = [];
  final List<String> applyPlanCalls = [];
  final List<Map<String, String>> lookupCalls = [];
  ProductLookup? nextLookupResult;
  Object? lookupFailWith;

  @override
  Future<List<ShoppingItem>> fetchList(String workspaceId, {String? ownerFilter}) async => [];

  @override
  Future<List<ShoppingItem>> fetchPrioritized(String workspaceId) async => [];

  @override
  Future<ShoppingPlanSummary> fetchPlan(String workspaceId, {int days = 7}) async =>
      ShoppingPlanSummary.fromJson(const {});

  @override
  Future<GenerateListResult> applyPlan(String workspaceId, {int days = 7}) async {
    applyPlanCalls.add(workspaceId);
    return GenerateListResult.fromJson(const {});
  }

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
  Future<ShoppingItem> resetProcurement(String workspaceId, int listId) async => _dummyItem();

  @override
  Future<ShoppingItem> confirmPackageProfile(
    String workspaceId,
    int listId, {
    required double packageSize,
    required String packageUnit,
  }) async =>
      _dummyItem();

  @override
  Future<List<ReserveProfile>> fetchReserveProfiles(String workspaceId) async =>
      List.of(_byWorkspace[workspaceId] ?? const []);

  @override
  Future<ReserveProfile> upsertReserveProfile(
    String workspaceId, {
    required String productKey,
    required String dimension,
    required double reserveAmount,
    required String displayName,
  }) async {
    upsertCalls.add({
      'workspaceId': workspaceId,
      'productKey': productKey,
      'dimension': dimension,
      'reserveAmount': reserveAmount,
      'displayName': displayName,
    });
    final profile = ReserveProfile(
      id: 99, workspaceId: workspaceId, productKey: productKey,
      dimension: dimension, reserveAmount: reserveAmount, displayName: displayName,
    );
    final list = _byWorkspace.putIfAbsent(workspaceId, () => []);
    list
      ..removeWhere((p) => p.productKey == productKey && p.dimension == dimension)
      ..add(profile);
    return profile;
  }

  @override
  Future<void> deleteReserveProfile(String workspaceId, int profileId) async {
    deleteCalls.add({'workspaceId': workspaceId, 'profileId': profileId});
    _byWorkspace[workspaceId]?.removeWhere((p) => p.id == profileId);
  }

  @override
  Future<ProductLookup> lookupProduct(String workspaceId, String query) async {
    lookupCalls.add({'workspaceId': workspaceId, 'query': query});
    final err = lookupFailWith;
    if (err != null) throw err;
    return nextLookupResult ??
        ProductLookup(
          productKey: query.toLowerCase(),
          dimension: 'mass',
          canonicalUnit: 'g',
          displayName: query,
          category: '📦 Sonstiges',
          icon: '📦',
        );
  }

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
        'id': 1,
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

Future<ProviderContainer> pumpReserveScreen(
  WidgetTester tester, {
  required FakeShoppingRepository repo,
  String workspaceId = 'ws-a',
}) async {
  final container = ProviderContainer(overrides: [
    shoppingRepositoryProvider.overrideWithValue(repo),
    activeWorkspaceIdProvider.overrideWithValue(workspaceId),
    activeUserIdProvider.overrideWithValue(1),
    householdSnapshotProvider.overrideWithValue(Household.soloFallback(workspaceId, 1)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ReserveProfilesScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('renders existing profiles with canonical unit copy (g/ml/Stk)',
      (tester) async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
        const ReserveProfile(
            id: 2, workspaceId: 'ws-a', productKey: 'milch',
            dimension: 'volume', reserveAmount: 1000, displayName: 'Milch'),
        const ReserveProfile(
            id: 3, workspaceId: 'ws-a', productKey: 'ei',
            dimension: 'count', reserveAmount: 6, displayName: 'Eier'),
      ],
    });
    await pumpReserveScreen(tester, repo: repo);

    expect(find.text('Mindestbestände'), findsOneWidget);
    expect(find.text('Nudeln'), findsOneWidget);
    expect(find.text('500 g Mindestbestand'), findsOneWidget);
    expect(find.text('Milch'), findsOneWidget);
    expect(find.text('1000 ml Mindestbestand'), findsOneWidget);
    expect(find.text('Eier'), findsOneWidget);
    expect(find.text('6 Stk Mindestbestand'), findsOneWidget);
  });

  testWidgets(
      'shows the real "Was soll nie ausgehen?" empty state with a working '
      'create CTA, not a dead-end pointer to a Shopping item', (tester) async {
    await pumpReserveScreen(tester, repo: FakeShoppingRepository());

    expect(find.text('Was soll nie ausgehen?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Mindestbestand hinzufügen'),
        findsOneWidget);
  });

  group('POL-57 P0D — creating a NEW reserve profile from empty state', () {
    testWidgets('the empty-state CTA opens the create sheet with starter '
        'suggestion chips', (tester) async {
      await pumpReserveScreen(tester, repo: FakeShoppingRepository());

      await tester.tap(find.widgetWithText(FilledButton, 'Mindestbestand hinzufügen'));
      await tester.pumpAndSettle();

      expect(find.text('Was soll nie ausgehen?'), findsWidgets);
      expect(find.widgetWithText(ActionChip, 'Milch'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'Toilettenpapier'), findsOneWidget);
    });

    testWidgets('the AppBar "+" also opens the create sheet when profiles '
        'already exist', (tester) async {
      final repo = FakeShoppingRepository(byWorkspace: {
        'ws-a': [
          const ReserveProfile(
              id: 1, workspaceId: 'ws-a', productKey: 'nudel',
              dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
        ],
      });
      await pumpReserveScreen(tester, repo: repo);

      await tester.tap(find.byTooltip('Mindestbestand hinzufügen'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ActionChip, 'Milch'), findsOneWidget);
    });

    testWidgets('tapping a starter suggestion fills the search box and '
        'searches — never auto-creates anything', (tester) async {
      final repo = FakeShoppingRepository()
        ..nextLookupResult = const ProductLookup(
          productKey: 'milch', dimension: 'volume', canonicalUnit: 'ml',
          displayName: 'Milch', category: '🥛 Kühlregal', icon: '🥛',
        );
      await pumpReserveScreen(tester, repo: repo);
      await tester.tap(find.widgetWithText(FilledButton, 'Mindestbestand hinzufügen'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ActionChip, 'Milch'));
      await tester.pumpAndSettle();

      expect(repo.lookupCalls, hasLength(1));
      expect(repo.lookupCalls.single['query'], 'Milch');
      expect(repo.upsertCalls, isEmpty,
          reason: 'a suggestion or search alone must never persist anything');
      // The resolved candidate card is now shown, with the amount step.
      expect(find.widgetWithText(TextField, 'Menge (ml)'), findsOneWidget);
    });

    testWidgets('search -> resolve -> amount -> save creates a brand-new '
        'profile for a product with no prior Shopping/Inventory row',
        (tester) async {
      final repo = FakeShoppingRepository()
        ..nextLookupResult = const ProductLookup(
          productKey: 'haferflocken', dimension: 'mass', canonicalUnit: 'g',
          displayName: 'Haferflocken', category: '🍞 Vorrat', icon: '🥣',
        );
      await pumpReserveScreen(tester, repo: repo);
      await tester.tap(find.widgetWithText(FilledButton, 'Mindestbestand hinzufügen'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'z. B. Milch'), 'Haferflocken');
      await tester.tap(find.widgetWithText(FilledButton, 'Suchen'));
      await tester.pumpAndSettle();

      expect(find.text('Haferflocken'), findsWidgets);
      await tester.enterText(find.widgetWithText(TextField, 'Menge (g)'), '500');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();

      expect(repo.upsertCalls, hasLength(1));
      expect(repo.upsertCalls.single['productKey'], 'haferflocken');
      expect(repo.upsertCalls.single['dimension'], 'mass');
      expect(repo.upsertCalls.single['reserveAmount'], 500.0);
      expect(repo.applyPlanCalls, isNotEmpty);
      // The sheet closed and the new profile is now visible in the list.
      expect(find.text('500 g Mindestbestand'), findsOneWidget);
    });

    testWidgets('a lookup failure renders its safe message, never a fake '
        'resolved candidate', (tester) async {
      final repo = FakeShoppingRepository()
        ..lookupFailWith =
            const ApiException(message: 'Suche fehlgeschlagen.', statusCode: 500);
      await pumpReserveScreen(tester, repo: repo);
      await tester.tap(find.widgetWithText(FilledButton, 'Mindestbestand hinzufügen'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'z. B. Milch'), 'Irgendwas');
      await tester.tap(find.widgetWithText(FilledButton, 'Suchen'));
      await tester.pumpAndSettle();

      expect(find.text('Suche fehlgeschlagen.'), findsOneWidget);
      expect(find.byType(ReserveProfileSection), findsNothing);
    });
  });

  testWidgets('tapping a row opens the edit sheet prefilled with the current amount',
      (tester) async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
      ],
    });
    await pumpReserveScreen(tester, repo: repo);

    await tester.tap(find.text('Nudeln'));
    await tester.pumpAndSettle();

    expect(find.text('Du möchtest 500 g zusätzlich zuhause haben.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Menge (g)'), findsOneWidget);
  });

  testWidgets('edit save calls the shared upsert path, regenerates, and refetches',
      (tester) async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
      ],
    });
    await pumpReserveScreen(tester, repo: repo);

    await tester.tap(find.text('Nudeln'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Menge (g)'), '750');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    expect(repo.upsertCalls, hasLength(1));
    expect(repo.upsertCalls.single['productKey'], 'nudel');
    expect(repo.upsertCalls.single['dimension'], 'mass');
    expect(repo.upsertCalls.single['reserveAmount'], 750.0);
    expect(repo.applyPlanCalls, isNotEmpty); // SPEC-017B regeneration ran
    expect(find.text('750 g Mindestbestand'), findsOneWidget); // list refetched
  });

  testWidgets('delete shows a confirmation dialog with the exact copy and cancel keeps the row',
      (tester) async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
      ],
    });
    await pumpReserveScreen(tester, repo: repo);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entfernen'));
    await tester.pumpAndSettle();

    expect(find.text('Mindestbestand entfernen?'), findsOneWidget);
    expect(
      find.text('POLAWARE berücksichtigt für Nudeln danach keinen Mindestbestand mehr.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, isEmpty);
    expect(find.text('Nudeln'), findsOneWidget); // row still present
  });

  testWidgets('confirming delete calls the shared delete path, regenerates, and refetches',
      (tester) async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln'),
      ],
    });
    await pumpReserveScreen(tester, repo: repo);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entfernen'));
    await tester.pumpAndSettle();
    // Two "Entfernen" now exist (the dialog action) — tap the dialog's.
    await tester.tap(find.widgetWithText(FilledButton, 'Entfernen'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, [{'workspaceId': 'ws-a', 'profileId': 1}]);
    expect(repo.applyPlanCalls, isNotEmpty);
    expect(find.text('Nudeln'), findsNothing);
    expect(find.text('Was soll nie ausgehen?'), findsOneWidget);
  });

  test('workspace switch refetches and never leaks the prior workspace\'s profiles', () async {
    final repo = FakeShoppingRepository(byWorkspace: {
      'ws-a': [
        const ReserveProfile(
            id: 1, workspaceId: 'ws-a', productKey: 'nudel',
            dimension: 'mass', reserveAmount: 500, displayName: 'Nudeln A-only'),
      ],
      'ws-b': [
        const ReserveProfile(
            id: 2, workspaceId: 'ws-b', productKey: 'milch',
            dimension: 'volume', reserveAmount: 1000, displayName: 'Milch B-only'),
      ],
    });

    final workspace = StateProvider<String>((ref) => 'ws-a');
    final container = ProviderContainer(overrides: [
      shoppingRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWith((ref) => ref.watch(workspace)),
    ]);
    addTearDown(container.dispose);

    final aProfiles = await container.read(reserveProfilesControllerProvider.future);
    expect(aProfiles.map((p) => p.displayName), ['Nudeln A-only']);

    container.read(workspace.notifier).state = 'ws-b';
    final bProfiles = await container.read(reserveProfilesControllerProvider.future);
    expect(bProfiles.map((p) => p.displayName), ['Milch B-only']);
    expect(bProfiles.any((p) => p.displayName.contains('A-only')), isFalse);
  });

  group('Shopping AppBar overflow menu', () {
    Future<void> pumpShoppingScreen(WidgetTester tester, FakeShoppingRepository repo) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shoppingRepositoryProvider.overrideWithValue(repo),
            activeWorkspaceIdProvider.overrideWithValue('ws-1'),
            activeUserIdProvider.overrideWithValue(1),
            householdSnapshotProvider.overrideWithValue(Household.soloFallback('ws-1', 1)),
          ],
          child: const MaterialApp(home: ShoppingScreen()),
        ),
      );
      await tester.pump();
    }

    testWidgets('lists exactly the two overflow actions, no 4th AppBar icon',
        (tester) async {
      await pumpShoppingScreen(tester, FakeShoppingRepository());

      expect(find.widgetWithIcon(IconButton, Icons.qr_code_scanner_rounded), findsNothing);
      expect(find.widgetWithIcon(IconButton, Icons.receipt_long_rounded), findsNothing);
      expect(find.byTooltip('Rezepte'), findsOneWidget); // still the one visible action

      await tester.tap(find.byTooltip('Weitere Aktionen'));
      await tester.pumpAndSettle();

      // SPEC-024: the old separate "Barcode scannen" (SPEC-018A) and
      // "Kassenbon scannen" (SPEC-003 placeholder) entries are replaced by
      // one unified "Einkauf erfassen" entry point.
      expect(find.text('Einkauf erfassen'), findsOneWidget);
      expect(find.text('Barcode scannen'), findsNothing);
      expect(find.text('Kassenbon scannen'), findsNothing);
      expect(find.text('Mindestbestände'), findsOneWidget);
    });

    testWidgets(
        'SPEC-024: Einkauf erfassen opens the unified Capture Purchase screen, not the old placeholder/legacy flows',
        (tester) async {
      await pumpShoppingScreen(tester, FakeShoppingRepository());
      await tester.tap(find.byTooltip('Weitere Aktionen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Einkauf erfassen'));
      await tester.pumpAndSettle();

      expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
      // The new screen's own empty-state entry points are visible — this
      // is the real unified flow, not the SPEC-003 static placeholder.
      expect(find.text('Kassenbon fotografieren'), findsOneWidget);
      expect(find.text('Barcode scannen'), findsOneWidget);
      expect(find.text('Manuell erfassen'), findsOneWidget);
      // A new full-screen route was pushed on top of the Shopping AppBar.
      expect(find.text('Einkauf'), findsNothing);
    });

    testWidgets('Mindestbestände pushes ReserveProfilesScreen', (tester) async {
      await pumpShoppingScreen(tester, FakeShoppingRepository());
      await tester.tap(find.byTooltip('Weitere Aktionen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mindestbestände'));
      await tester.pumpAndSettle();

      expect(find.byType(ReserveProfilesScreen), findsOneWidget);
    });
  });
}

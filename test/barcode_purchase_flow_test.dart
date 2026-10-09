import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/utils/idempotency_key.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/state/shopping_controller.dart';

/// SPEC-018A focused tests: the ONE new controller command
/// (`ShoppingController.purchaseByBarcode`), the response model, the client
/// idempotency-key utility, and the repository's exact wire format for
/// `POST /shopping/{ws}/barcode-purchase`.
///
/// The camera-driven scanning stage itself (`BarcodeScannerView`) is not
/// exercised here — it needs real camera hardware/plugin bindings that
/// don't exist in the Flutter test environment; its contract (single
/// accepted detection, no re-emission) already has its own test coverage
/// via the Calories scan flow that reuses the exact same widget.

class _RecordingShoppingRepository implements ShoppingRepository {
  final List<Map<String, dynamic>> barcodePurchaseCalls = [];
  BarcodePurchaseResult? nextResult;
  Object? failWith;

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
  }) async {
    barcodePurchaseCalls.add({
      'workspaceId': workspaceId,
      'idempotencyKey': idempotencyKey,
      'itemName': itemName,
      'amount': amount,
      'unit': unit,
      'estPrice': estPrice,
      'barcode': barcode,
    });
    if (failWith != null) throw failWith!;
    return nextResult ??
        const BarcodePurchaseResult(
          transferred: 1, assetCost: 1.99, inventoryItemId: 42, replayed: false,
        );
  }

  // --- Every other ShoppingRepository method: not exercised by these
  // tests, so each simply returns an empty/neutral result rather than
  // reimplementing unrelated business logic.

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
      throw UnimplementedError();
  @override
  Future<ShoppingItem> updateItem(
          String workspaceId, int listId, Map<String, dynamic> changes) async =>
      throw UnimplementedError();
  @override
  Future<void> deleteItem(String workspaceId, int listId) async {}
  @override
  Future<ShoppingItem> setChecked(String workspaceId, int listId, bool checked) async =>
      throw UnimplementedError();
  @override
  Future<TransferResult> transferOneToFridge(String workspaceId, int listId) async =>
      TransferResult.fromJson(const {});
  @override
  Future<TransferResult> transferCheckedToFridge(String workspaceId) async =>
      TransferResult.fromJson(const {});
  @override
  Future<ShoppingItem> resetProcurement(String workspaceId, int listId) async =>
      throw UnimplementedError();
  @override
  Future<ShoppingItem> confirmPackageProfile(
    String workspaceId,
    int listId, {
    required double packageSize,
    required String packageUnit,
  }) async =>
      throw UnimplementedError();
  @override
  Future<List<ReserveProfile>> fetchReserveProfiles(String workspaceId) async => [];
  @override
  Future<ReserveProfile> upsertReserveProfile(
    String workspaceId, {
    required String productKey,
    required String dimension,
    required double reserveAmount,
    required String displayName,
  }) async =>
      throw UnimplementedError();
  @override
  Future<void> deleteReserveProfile(String workspaceId, int profileId) async {}
  @override
  Future<ProductLookup> lookupProduct(String workspaceId, String query) async =>
      throw UnimplementedError();
}

ProviderContainer _buildContainer(_RecordingShoppingRepository repo) => ProviderContainer(
      overrides: [
        shoppingRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-barcode-test'),
        activeUserIdProvider.overrideWithValue(1),
      ],
    );

void main() {
  group('ShoppingController.purchaseByBarcode', () {
    test('calls the repository exactly once with the confirmed purchase facts', () async {
      final repo = _RecordingShoppingRepository();
      final container = _buildContainer(repo);
      addTearDown(container.dispose);

      final result = await container.read(shoppingControllerProvider.notifier).purchaseByBarcode(
            idempotencyKey: 'fixed-key-123',
            itemName: 'Fusilli Bio',
            amount: 500,
            unit: 'g',
            estPrice: 1.99,
            barcode: '4008400205852',
          );

      expect(repo.barcodePurchaseCalls, hasLength(1));
      final call = repo.barcodePurchaseCalls.single;
      expect(call['workspaceId'], 'ws-barcode-test');
      expect(call['idempotencyKey'], 'fixed-key-123');
      expect(call['itemName'], 'Fusilli Bio');
      expect(call['amount'], 500.0);
      expect(call['unit'], 'g');
      expect(call['estPrice'], 1.99);
      expect(call['barcode'], '4008400205852');
      expect(result.inventoryItemId, 42);
      expect(result.replayed, isFalse);
    });

    test('a replayed=true response is treated as a normal success, not an error', () async {
      final repo = _RecordingShoppingRepository()
        ..nextResult = const BarcodePurchaseResult(
          transferred: 1, assetCost: 1.99, inventoryItemId: 42, replayed: true,
        );
      final container = _buildContainer(repo);
      addTearDown(container.dispose);

      final result = await container.read(shoppingControllerProvider.notifier).purchaseByBarcode(
            idempotencyKey: 'retry-key',
            itemName: 'Fusilli Bio',
            amount: 500,
            unit: 'g',
            estPrice: 1.99,
          );

      expect(result.replayed, isTrue);
      expect(repo.barcodePurchaseCalls, hasLength(1));
    });

    test('a repository failure propagates to the caller (no silent success)', () async {
      final repo = _RecordingShoppingRepository()..failWith = Exception('boom');
      final container = _buildContainer(repo);
      addTearDown(container.dispose);

      expect(
        () => container.read(shoppingControllerProvider.notifier).purchaseByBarcode(
              idempotencyKey: 'k',
              itemName: 'X',
              amount: 1,
              unit: 'Stk',
              estPrice: 1,
            ),
        throwsException,
      );
    });
  });

  group('BarcodePurchaseResult.fromJson', () {
    test('parses every field, defaulting replayed to false when absent', () {
      final result = BarcodePurchaseResult.fromJson(const {
        'transferred': 1,
        'asset_cost': 2.5,
        'inventory_item_id': 7,
      });
      expect(result.transferred, 1);
      expect(result.assetCost, 2.5);
      expect(result.inventoryItemId, 7);
      expect(result.replayed, isFalse);
    });

    test('parses replayed=true explicitly', () {
      final result = BarcodePurchaseResult.fromJson(const {
        'transferred': 1, 'asset_cost': 2.5, 'inventory_item_id': 7, 'replayed': true,
      });
      expect(result.replayed, isTrue);
    });
  });

  group('generateIdempotencyKey', () {
    test('produces a well-formed v4 UUID string', () {
      final key = generateIdempotencyKey();
      final pattern = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(pattern.hasMatch(key), isTrue, reason: 'got: $key');
    });

    test('is different on every call (never reused across distinct flow instances)', () {
      final keys = List.generate(20, (_) => generateIdempotencyKey()).toSet();
      expect(keys, hasLength(20));
    });
  });

  group('ShoppingRepository.barcodePurchase wire format', () {
    // Uses Dio's public InterceptorsWrapper to resolve the request in
    // place (no real socket, no HttpClientAdapter reimplementation) —
    // options.data is captured before serialization, exactly the Map
    // `postObject(body: ...)` was called with.
    test('POSTs the exact confirmed fields to /shopping/{ws}/barcode-purchase', () async {
      String? capturedPath;
      Map<String, dynamic>? capturedBody;

      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedPath = options.path;
          capturedBody = (options.data as Map).cast<String, dynamic>();
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'transferred': 1, 'asset_cost': 1.99, 'inventory_item_id': 42, 'replayed': false,
            },
          ));
        },
      ));
      final repo = ShoppingRepository(ApiClient(dio: dio));

      final result = await repo.barcodePurchase(
        'ws-1',
        idempotencyKey: 'key-abc',
        itemName: 'Fusilli Bio',
        amount: 500,
        unit: 'g',
        estPrice: 1.99,
        barcode: '4008400205852',
      );

      expect(capturedPath, '/shopping/ws-1/barcode-purchase');
      expect(capturedBody, {
        'idempotency_key': 'key-abc',
        'item_name': 'Fusilli Bio',
        'amount': 500.0,
        'unit': 'g',
        'est_price': 1.99,
        'barcode': '4008400205852',
        'household_owned': true,
        'visibility_tag': 'household',
      });
      expect(result.inventoryItemId, 42);
    });

    test('omits barcode from the body when not supplied', () async {
      Map<String, dynamic>? capturedBody;
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedBody = (options.data as Map).cast<String, dynamic>();
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'transferred': 1, 'asset_cost': 1.0, 'inventory_item_id': 1, 'replayed': false},
          ));
        },
      ));
      final repo = ShoppingRepository(ApiClient(dio: dio));

      await repo.barcodePurchase(
        'ws-1', idempotencyKey: 'k', itemName: 'X', amount: 1, unit: 'Stk', estPrice: 1,
      );

      expect(capturedBody!.containsKey('barcode'), isFalse);
    });
  });
}

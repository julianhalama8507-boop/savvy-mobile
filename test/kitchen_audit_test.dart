import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';
import 'package:savvy/features/kitchen/widgets/kitchen_audit_sheet.dart';

/// SPEC-021A focused tests for the repaired, READ-ONLY Kitchen Audit flow:
/// the structured extraction model, the repository's real wire contract
/// (`POST /ai/{ws}/kitchen-audit/extract` with `{"transcript": ...}`, NOT
/// `/chat`), the controller's now-sync-free behavior, and the sheet's
/// honest, read-only rendering.

class FakeInventoryRepository implements InventoryRepository {
  int fetchInventoryCallCount = 0;
  int runKitchenAuditCallCount = 0;
  final List<Map<String, String>> runKitchenAuditCalls = [];
  KitchenAuditExtractionResult? nextResult;
  Object? failWith;

  /// Completes manually when set — lets a test hold a request "in flight"
  /// deterministically (no sleeps, no timers).
  Completer<void>? gate;

  @override
  Future<List<InventoryItem>> fetchInventory(String workspaceId,
      {String? ownerFilter}) async {
    fetchInventoryCallCount++;
    return const [];
  }

  @override
  Future<List<ExpiryRadarItem>> fetchExpiryRadar(String workspaceId,
      {int daysAhead = 2}) async =>
      const [];

  @override
  Future<InventoryItem> consume(
          String workspaceId, int itemId, double amount) async =>
      throw UnimplementedError();

  @override
  Future<DiscardResult> discard(String workspaceId, int itemId,
          {bool asWaste = true}) async =>
      throw UnimplementedError();

  @override
  Future<InventoryItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    required DateTime expirationDate,
    required double amount,
    required String unit,
    required double pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation location = StorageLocation.fridge,
    bool isMealPrep = false,
  }) async =>
      throw UnimplementedError();

  @override
  Future<InventoryItem> updateItem(
          String workspaceId, int itemId, Map<String, dynamic> changes) async =>
      throw UnimplementedError();

  @override
  Future<void> deleteItem(String workspaceId, int itemId) async {}

  @override
  Future<KitchenAuditExtractionResult> runKitchenAudit(
      String workspaceId, String transcript) async {
    runKitchenAuditCallCount++;
    runKitchenAuditCalls.add({'workspaceId': workspaceId, 'transcript': transcript});
    if (gate != null) await gate!.future;
    final error = failWith;
    if (error != null) throw error;
    return nextResult ??
        const KitchenAuditExtractionResult(
          items: [],
          provider: 'local',
          degraded: false,
          requestId: 'req-1',
        );
  }
}

void main() {
  group('KitchenAuditCandidate.fromJson (SPEC-021A)', () {
    test('parses a fully-known candidate', () {
      final candidate = KitchenAuditCandidate.fromJson({
        'item_name': 'Nudeln',
        'quantity': 500,
        'unit': 'g',
        'ownership_hint': 'household',
      });

      expect(candidate.itemName, 'Nudeln');
      expect(candidate.quantity, 500.0);
      expect(candidate.unit, 'g');
      expect(candidate.ownershipHint, KitchenAuditOwnershipHint.household);
    });

    test('nullable quantity/unit/ownership_hint parse as real Dart nulls, '
        'never a fabricated default', () {
      final candidate = KitchenAuditCandidate.fromJson({
        'item_name': 'Milch',
        'quantity': null,
        'unit': null,
        'ownership_hint': null,
      });

      expect(candidate.quantity, isNull);
      expect(candidate.unit, isNull);
      expect(candidate.ownershipHint, isNull);
      expect(candidate.quantity, isNot(1.0));
      expect(candidate.unit, isNot('Stk'));
    });

    test('an unrecognized ownership_hint value stays null, never coerced '
        'into household or private', () {
      final candidate = KitchenAuditCandidate.fromJson({
        'item_name': 'Butter',
        'ownership_hint': 'shared',
      });

      expect(candidate.ownershipHint, isNull);
    });

    test('a missing item_name fails parsing honestly', () {
      expect(
        () => KitchenAuditCandidate.fromJson({'quantity': 1, 'unit': 'Stk'}),
        throwsFormatException,
      );
    });
  });

  group('KitchenAuditExtractionResult.fromJson (SPEC-021A)', () {
    test('parses a full backend-shaped response', () {
      final result = KitchenAuditExtractionResult.fromJson({
        'items': [
          {'item_name': 'Eier', 'quantity': 6, 'unit': 'Stk', 'ownership_hint': 'household'},
        ],
        'provider': 'openai',
        'degraded': false,
        'error_code': null,
        'model': 'gpt-4o-mini',
        'request_id': 'req-1',
      });

      expect(result.items.single.itemName, 'Eier');
      expect(result.items.single.quantity, 6.0);
      expect(result.provider, 'openai');
      expect(result.degraded, isFalse);
      expect(result.model, 'gpt-4o-mini');
      expect(result.requestId, 'req-1');
      expect(result.isAi, isTrue);
      expect(result.gatewayDisabled, isFalse);
    });

    test('an empty items list is a valid result', () {
      final result = KitchenAuditExtractionResult.fromJson({
        'items': [],
        'provider': 'local',
        'degraded': false,
        'error_code': null,
        'model': null,
        'request_id': 'req-2',
      });

      expect(result.items, isEmpty);
      expect(result.gatewayDisabled, isTrue);
    });

    test('a missing required field (request_id) fails parsing honestly '
        'instead of substituting an empty string', () {
      expect(
        () => KitchenAuditExtractionResult.fromJson({
          'items': [],
          'provider': 'local',
          'degraded': false,
        }),
        throwsFormatException,
      );
    });

    test('a missing required field (provider) fails parsing honestly '
        'instead of substituting "local"', () {
      expect(
        () => KitchenAuditExtractionResult.fromJson({
          'items': [],
          'degraded': false,
          'request_id': 'req-3',
        }),
        throwsFormatException,
      );
    });
  });

  group('InventoryRepository.runKitchenAudit — wire contract (SPEC-021A)', () {
    test('POSTs to kitchen-audit/extract with a transcript body, never /chat', () async {
      String? capturedPath;
      Map<String, dynamic>? capturedBody;

      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        capturedPath = options.path;
        capturedBody = (options.data as Map).cast<String, dynamic>();
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'items': [
              {'item_name': 'Nudeln', 'quantity': 500, 'unit': 'g', 'ownership_hint': null},
            ],
            'provider': 'local',
            'degraded': false,
            'error_code': null,
            'model': null,
            'request_id': 'req-xyz',
          },
        ));
      }));
      final repo = InventoryRepository(ApiClient(dio: dio));

      final result = await repo.runKitchenAudit('ws-1', '500 g Nudeln');

      expect(capturedPath, '/ai/ws-1/kitchen-audit/extract');
      expect(capturedBody, {'transcript': '500 g Nudeln'});
      expect(capturedPath, isNot(contains('/chat')));
      expect(capturedBody!.containsKey('message'), isFalse);
      expect(result.items.single.itemName, 'Nudeln');
      expect(result.items.single.quantity, 500.0);
      expect(result.items.single.unit, 'g');
      expect(result.items.single.ownershipHint, isNull);
      expect(result.requestId, 'req-xyz');
    });
  });

  group('InventoryController.runAudit — read-only (SPEC-021A)', () {
    ProviderContainer buildContainer(FakeInventoryRepository repo) =>
        ProviderContainer(overrides: [
          inventoryRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-audit-test'),
          activeUserIdProvider.overrideWithValue(1),
        ]);

    test('returns the structured extraction result and triggers no domain '
        'sync/refresh', () async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Eier', quantity: 2)],
          provider: 'local',
          degraded: false,
          requestId: 'req-1',
        );
      final container = buildContainer(repo);
      addTearDown(container.dispose);

      // Forces InventoryController.build() to run once.
      await container.read(inventoryControllerProvider.future);
      expect(repo.fetchInventoryCallCount, 1);

      final result =
          await container.read(inventoryControllerProvider.notifier).runAudit('2 Eier');

      expect(result.items.single.itemName, 'Eier');
      expect(repo.runKitchenAuditCallCount, 1);
      expect(repo.runKitchenAuditCalls.single['workspaceId'], 'ws-audit-test');
      expect(repo.runKitchenAuditCalls.single['transcript'], '2 Eier');
      // A domain sync (syncAllDomains) would call InventoryController.build()
      // again via refresh() -- proven absent because fetchInventory was
      // never called a second time.
      expect(repo.fetchInventoryCallCount, 1,
          reason: 'a read-only extraction must not re-sync any domain, '
              'Inventory included');
    });
  });

  group('KitchenAuditSheet — honest, read-only UI (SPEC-021A)', () {
    Widget buildTestApp(FakeInventoryRepository repo) {
      return ProviderScope(
        overrides: [
          inventoryRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-audit-test'),
          activeUserIdProvider.overrideWithValue(1),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showKitchenAuditSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shows the honest title/copy, never the old recipe-generator '
        'wording', (tester) async {
      await tester.pumpWidget(buildTestApp(FakeInventoryRepository()));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Bestand erkennen'), findsOneWidget);
      expect(find.text('Bestand analysieren'), findsOneWidget);
      expect(find.textContaining('Rezept'), findsNothing);
      expect(find.textContaining('Recipe'), findsNothing);
    });

    testWidgets('renders a fully-known candidate with its real quantity/unit',
        (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Nudeln', quantity: 500, unit: 'g')],
          provider: 'local',
          degraded: false,
          requestId: 'req-1',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '500 g Nudeln');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Nudeln'), findsOneWidget);
      expect(find.textContaining('Menge: 500 g'), findsOneWidget);
    });

    testWidgets('renders unknown quantity/unit and unknown ownership truthfully, '
        'never as a fabricated 1 Stk / Haushalt', (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Milch')],
          provider: 'local',
          degraded: false,
          requestId: 'req-2',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'etwas Milch');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Menge nicht sicher erkannt'), findsOneWidget);
      expect(find.textContaining('Zuordnung offen'), findsOneWidget);
      expect(find.textContaining('1 Stk'), findsNothing);
      expect(find.text('Haushalt'), findsNothing);
    });

    testWidgets('shows the read-only notice and offers no save/confirm/'
        'add-to-Inventory action', (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Eier', quantity: 2)],
          provider: 'local',
          degraded: false,
          requestId: 'req-3',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '2 Eier');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Nur Vorschläge – noch nicht gespeichert.'), findsOneWidget);
      expect(find.textContaining('Speichern'), findsNothing);
      expect(find.textContaining('Bestätigen'), findsNothing);
      expect(find.textContaining('Hinzufügen'), findsNothing);
    });

    testWidgets('an empty candidate list renders a calm empty state, not an error',
        (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [],
          provider: 'local',
          degraded: false,
          requestId: 'req-4',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'asdkjfh');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Keine sicheren Lebensmittel erkannt.'), findsOneWidget);
    });

    testWidgets('an ApiException renders its safe user message', (tester) async {
      final repo = FakeInventoryRepository()
        ..failWith = const ApiException(message: 'Ups, das hat nicht geklappt.', statusCode: 500);
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Eier');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Ups, das hat nicht geklappt.'), findsOneWidget);
    });

    testWidgets('a second submit while the first is unresolved does not send '
        'a second request', (tester) async {
      final repo = FakeInventoryRepository()..gate = Completer<void>();
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Eier');
      await tester.tap(find.text('Bestand analysieren'));
      // No pump in between: the widget tree has not rebuilt (and thus not
      // disabled the button) yet, but the internal `_sending` guard is
      // already set -- this is exactly the race the guard exists for.
      await tester.tap(find.text('Bestand analysieren'));

      repo.gate!.complete();
      await tester.pumpAndSettle();

      expect(repo.runKitchenAuditCallCount, 1);
    });
  });
}

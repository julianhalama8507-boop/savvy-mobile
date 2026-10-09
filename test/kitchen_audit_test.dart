import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';
import 'package:savvy/features/kitchen/widgets/kitchen_audit_sheet.dart';

/// SPEC-021A + POL-57 pre-beta pass focused tests for the Kitchen Audit
/// flow: the structured extraction model, the repository's real wire
/// contract (`POST /ai/{ws}/kitchen-audit/extract` with
/// `{"transcript": ...}`, NOT `/chat`), the extraction controller's
/// sync-free behavior, and — new in this pass — the review/confirm step
/// that actually persists reviewed candidates to Inventory without ever
/// fabricating a price/expiry/storage location.

class FakeInventoryRepository implements InventoryRepository {
  int fetchInventoryCallCount = 0;
  int runKitchenAuditCallCount = 0;
  final List<Map<String, String>> runKitchenAuditCalls = [];
  KitchenAuditExtractionResult? nextResult;
  Object? failWith;

  /// Completes manually when set — lets a test hold a request "in flight"
  /// deterministically (no sleeps, no timers).
  Completer<void>? gate;

  final List<Map<String, dynamic>> addItemCalls = [];
  final Set<String> failAddItemForNames = {};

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
  Future<ConsumeResult> consume(
          String workspaceId, int itemId, double amount) async =>
      throw UnimplementedError();

  @override
  Future<ConsumptionReversalResult> reverseConsumption(
          String workspaceId, int eventId) async =>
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
    DateTime? expirationDate,
    required double amount,
    required String unit,
    double? pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation? location,
    bool? isMealPrep,
    String source = 'manual',
  }) async {
    addItemCalls.add({
      'workspaceId': workspaceId,
      'itemName': itemName,
      'category': category,
      'expirationDate': expirationDate,
      'amount': amount,
      'unit': unit,
      'pricePerUnit': pricePerUnit,
      'location': location,
      'source': source,
    });
    if (failAddItemForNames.contains(itemName)) {
      throw const ApiException(message: 'Konnte nicht gespeichert werden.', statusCode: 500);
    }
    return InventoryItem(
      id: addItemCalls.length,
      workspaceId: workspaceId,
      userId: 1,
      itemName: itemName,
      category: category,
      expirationDate: expirationDate,
      amount: amount,
      pricePerUnit: pricePerUnit ?? 0,
      icon: '📦',
      unit: unit,
      source: source,
      location: location ?? StorageLocation.fridge,
      isPreparedMeal: false,
      ownership: ownership,
      priceKnowledge: pricePerUnit == null ? FactKnowledge.unknown : FactKnowledge.known,
      storageKnowledge: location == null ? FactKnowledge.unknown : FactKnowledge.known,
      mealPrepKnowledge: FactKnowledge.unknown,
    );
  }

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

  group('InventoryRepository.addItem — nullable price/expiry wire contract '
      '(POL-57 pre-beta pass)', () {
    test('omits price_per_unit and expiration_date entirely when null, '
        'never sends 0.0 or a fabricated date', () async {
      Map<String, dynamic>? capturedBody;
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        capturedBody = (options.data as Map).cast<String, dynamic>();
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 201,
          data: {
            'id': 1, 'workspace_id': 'ws-1', 'user_id': 1, 'item_name': 'Nudeln',
            'category': '📦 Sonstiges', 'expiration_date': null, 'amount': 1.0,
            'price_per_unit': 0.0, 'icon': '📦', 'unit': 'Stk', 'source': 'manual',
            'storage_location': 'fridge', 'is_meal_prep': false,
          },
        ));
      }));
      final repo = InventoryRepository(ApiClient(dio: dio));

      await repo.addItem(
        'ws-1',
        itemName: 'Nudeln',
        category: '📦 Sonstiges',
        amount: 1,
        unit: 'Stk',
      );

      expect(capturedBody!.containsKey('price_per_unit'), isFalse);
      expect(capturedBody!.containsKey('expiration_date'), isFalse);
      expect(capturedBody!.containsKey('storage_location'), isFalse);
    });

    test('still sends price_per_unit/expiration_date when explicitly provided '
        '(existing Quick-Add form behavior unaffected)', () async {
      Map<String, dynamic>? capturedBody;
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        capturedBody = (options.data as Map).cast<String, dynamic>();
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 201,
          data: {
            'id': 1, 'workspace_id': 'ws-1', 'user_id': 1, 'item_name': 'Nudeln',
            'category': '📦 Sonstiges', 'expiration_date': '2026-01-01', 'amount': 1.0,
            'price_per_unit': 2.5, 'icon': '📦', 'unit': 'Stk', 'source': 'manual',
            'storage_location': 'fridge', 'is_meal_prep': false,
          },
        ));
      }));
      final repo = InventoryRepository(ApiClient(dio: dio));

      await repo.addItem(
        'ws-1',
        itemName: 'Nudeln',
        category: '📦 Sonstiges',
        amount: 1,
        unit: 'Stk',
        expirationDate: DateTime(2026, 1, 1),
        pricePerUnit: 2.5,
      );

      expect(capturedBody!['price_per_unit'], 2.5);
      expect(capturedBody!['expiration_date'], '2026-01-01');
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

  group('InventoryController.confirmKitchenAuditCandidates — POL-57 pre-beta '
      'pass: extraction becomes real inventory', () {
    ProviderContainer buildContainer(FakeInventoryRepository repo) =>
        ProviderContainer(overrides: [
          inventoryRepositoryProvider.overrideWithValue(repo),
          activeWorkspaceIdProvider.overrideWithValue('ws-audit-test'),
          activeUserIdProvider.overrideWithValue(1),
        ]);

    test('persists every confirmed item and refreshes inventory afterward', () async {
      final repo = FakeInventoryRepository();
      final container = buildContainer(repo);
      addTearDown(container.dispose);
      await container.read(inventoryControllerProvider.future);
      expect(repo.fetchInventoryCallCount, 1);

      final result = await container
          .read(inventoryControllerProvider.notifier)
          .confirmKitchenAuditCandidates(const [
        ConfirmedKitchenAuditItem(itemName: 'Nudeln', amount: 500, unit: 'g'),
        ConfirmedKitchenAuditItem(itemName: 'Eier', amount: 6, unit: 'Stk'),
      ]);

      expect(result.allSucceeded, isTrue);
      expect(result.succeededCount, 2);
      expect(repo.addItemCalls, hasLength(2));
      expect(repo.addItemCalls[0]['itemName'], 'Nudeln');
      expect(repo.addItemCalls[0]['amount'], 500.0);
      expect(repo.addItemCalls[0]['unit'], 'g');
      // Never a fabricated price/expiry/storage.
      expect(repo.addItemCalls[0]['pricePerUnit'], isNull);
      expect(repo.addItemCalls[0]['expirationDate'], isNull);
      expect(repo.addItemCalls[0]['location'], isNull);
      // Inventory refreshed after real persistence -- the empty->populated
      // transition the Kitchen hero depends on.
      expect(repo.fetchInventoryCallCount, 2);
    });

    test('a partial failure never presents everything as saved', () async {
      final repo = FakeInventoryRepository()..failAddItemForNames.add('Eier');
      final container = buildContainer(repo);
      addTearDown(container.dispose);
      await container.read(inventoryControllerProvider.future);

      final result = await container
          .read(inventoryControllerProvider.notifier)
          .confirmKitchenAuditCandidates(const [
        ConfirmedKitchenAuditItem(itemName: 'Nudeln', amount: 500, unit: 'g'),
        ConfirmedKitchenAuditItem(itemName: 'Eier', amount: 6, unit: 'Stk'),
      ]);

      expect(result.allSucceeded, isFalse);
      expect(result.succeededCount, 1);
      expect(result.failedItemNames, ['Eier']);
    });

    test('an empty confirmed list persists nothing and never refreshes', () async {
      final repo = FakeInventoryRepository();
      final container = buildContainer(repo);
      addTearDown(container.dispose);
      await container.read(inventoryControllerProvider.future);
      final fetchCountBefore = repo.fetchInventoryCallCount;

      final result = await container
          .read(inventoryControllerProvider.notifier)
          .confirmKitchenAuditCandidates(const []);

      expect(result.succeededCount, 0);
      expect(repo.addItemCalls, isEmpty);
      expect(repo.fetchInventoryCallCount, fetchCountBefore);
    });
  });

  group('KitchenAuditSheet — review + confirm UI (POL-57 pre-beta pass)', () {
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

    testWidgets('shows the honest title/copy', (tester) async {
      await tester.pumpWidget(buildTestApp(FakeInventoryRepository()));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Bestand erkennen'), findsOneWidget);
      expect(find.text('Bestand analysieren'), findsOneWidget);
      expect(find.textContaining('Rezept'), findsNothing);
      expect(find.textContaining('Recipe'), findsNothing);
    });

    testWidgets('renders a fully-known candidate pre-filled with its real '
        'quantity/unit, editable', (tester) async {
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

      await tester.enterText(find.byType(TextField).first, '500 g Nudeln');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Nudeln'), findsOneWidget);
      expect(find.text('500'), findsOneWidget);
      expect(find.text('g'), findsOneWidget);
      expect(find.text('Alles übernehmen'), findsOneWidget);
    });

    KitchenAuditExtractionResult unknownAmountResult() =>
        const KitchenAuditExtractionResult(
          items: [
            KitchenAuditCandidate(itemName: 'Reis'),
            KitchenAuditCandidate(itemName: 'Bananen', quantity: 4, unit: 'Stk'),
            KitchenAuditCandidate(itemName: 'Milch'),
            KitchenAuditCandidate(itemName: 'Hähnchen', quantity: 500, unit: 'g'),
          ],
          provider: 'openai',
          degraded: false,
          requestId: 'req-2',
        );

    Future<void> analyze(WidgetTester tester, FakeInventoryRepository repo) async {
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Reis, Bananen, Milch');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();
    }

    Finder amountField(int row) => find.byType(TextField).at(1 + row * 3 + 1);
    Finder unitField(int row) => find.byType(TextField).at(1 + row * 3 + 2);

    testWidgets('unknown quantity/unit stays EMPTY and visibly "Menge fehlt" — '
        'never a guessed 1 / Stk', (tester) async {
      final repo = FakeInventoryRepository()..nextResult = unknownAmountResult();
      await analyze(tester, repo);

      expect(find.text('Reis'), findsOneWidget);
      expect(find.text('Milch'), findsOneWidget);
      // Known rows keep exactly their real values; the unknown ones show
      // NO number and NO unit (only the hint placeholders).
      expect(find.text('4'), findsOneWidget);
      expect(find.text('500'), findsOneWidget);
      expect(find.text('1'), findsNothing);
      expect(find.text('Stk'), findsOneWidget); // only Bananen's real unit
      String amountText(int row) =>
          tester.widget<TextField>(amountField(row)).controller!.text;
      String unitText(int row) =>
          tester.widget<TextField>(unitField(row)).controller!.text;
      // Reis (0) and Milch (2): empty controllers, "Menge fehlt" hint.
      for (final row in [0, 2]) {
        expect(amountText(row), isEmpty);
        expect(unitText(row), isEmpty);
        expect(tester.widget<TextField>(amountField(row)).decoration!.hintText,
            'Menge fehlt');
      }
      expect((amountText(1), unitText(1)), ('4', 'Stk'));
      expect((amountText(3), unitText(3)), ('500', 'g'));
    });

    testWidgets('a selected unknown candidate cannot silently persist: inline '
        'errors, nothing saved, nothing dropped', (tester) async {
      final repo = FakeInventoryRepository()..nextResult = unknownAmountResult();
      await analyze(tester, repo);

      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls, isEmpty);
      expect(
        find.text('Bitte Menge und Einheit ergänzen oder den Artikel abwählen.'),
        findsOneWidget,
      );
      // Inline: Reis (0) + Milch (2) show the errors; complete rows don't.
      String? amountError(int row) =>
          tester.widget<TextField>(amountField(row)).decoration!.errorText;
      String? unitError(int row) =>
          tester.widget<TextField>(unitField(row)).decoration!.errorText;
      for (final row in [0, 2]) {
        expect(amountError(row), 'Menge fehlt');
        expect(unitError(row), 'Einheit fehlt');
      }
      for (final row in [1, 3]) {
        expect(amountError(row), isNull);
        expect(unitError(row), isNull);
      }
      // All four candidates are still in review.
      expect(find.byType(Checkbox), findsNWidgets(4));
    });

    testWidgets('entering a real amount + unit for the unknown rows lets '
        'everything persist exactly as reviewed', (tester) async {
      final repo = FakeInventoryRepository()..nextResult = unknownAmountResult();
      await analyze(tester, repo);

      await tester.enterText(amountField(0), '500');
      await tester.enterText(unitField(0), 'g');
      // Deselect Milch instead of guessing an amount for it.
      await tester.tap(find.byType(Checkbox).at(2));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      final saved = {
        for (final c in repo.addItemCalls)
          c['itemName']: (c['amount'], c['unit']),
      };
      expect(saved, {
        'Reis': (500.0, 'g'),
        'Bananen': (4.0, 'Stk'),
        'Hähnchen': (500.0, 'g'),
      });
      expect(saved.containsKey('Milch'), isFalse);
    });

    testWidgets('deselecting every unknown candidate lets the valid ones '
        'persist without any edit', (tester) async {
      final repo = FakeInventoryRepository()..nextResult = unknownAmountResult();
      await analyze(tester, repo);

      await tester.tap(find.byType(Checkbox).at(0));
      await tester.tap(find.byType(Checkbox).at(2));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls.map((c) => c['itemName']), ['Bananen', 'Hähnchen']);
    });

    testWidgets('a non-positive amount is rejected like a missing one', (
      tester,
    ) async {
      final repo = FakeInventoryRepository()..nextResult = unknownAmountResult();
      await analyze(tester, repo);

      await tester.enterText(amountField(0), '0');
      await tester.enterText(unitField(0), 'g');
      await tester.tap(find.byType(Checkbox).at(2));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls, isEmpty);
      expect(find.text('Ungültig'), findsOneWidget);
    });

    testWidgets('old fully-valid payloads still work with no extra step', (
      tester,
    ) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Eier', quantity: 6, unit: 'Stk')],
          provider: 'local',
          degraded: false,
          requestId: 'req-old',
        );
      await analyze(tester, repo);
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();
      expect(repo.addItemCalls.single['amount'], 6.0);
      expect(repo.addItemCalls.single['unit'], 'Stk');
    });

    testWidgets('confirming persists the candidate and clears the review list',
        (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [KitchenAuditCandidate(itemName: 'Eier', quantity: 6, unit: 'Stk')],
          provider: 'local',
          degraded: false,
          requestId: 'req-3',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '6 Eier');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls, hasLength(1));
      expect(repo.addItemCalls.single['itemName'], 'Eier');
      expect(find.text('1 Artikel gespeichert.'), findsOneWidget);
      // The review list is gone — nothing left presented as "not yet saved".
      expect(find.text('Alles übernehmen'), findsNothing);
    });

    testWidgets('deselecting a candidate excludes it from the confirm call',
        (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [
            KitchenAuditCandidate(itemName: 'Eier', quantity: 6, unit: 'Stk'),
            KitchenAuditCandidate(itemName: 'Nudeln', quantity: 500, unit: 'g'),
          ],
          provider: 'local',
          degraded: false,
          requestId: 'req-4',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '6 Eier, 500g Nudeln');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      // Deselect the first candidate row (Eier).
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls, hasLength(1));
      expect(repo.addItemCalls.single['itemName'], 'Nudeln');
    });

    testWidgets('an empty candidate list renders a calm empty state, not an error',
        (tester) async {
      final repo = FakeInventoryRepository()
        ..nextResult = const KitchenAuditExtractionResult(
          items: [],
          provider: 'local',
          degraded: false,
          requestId: 'req-5',
        );
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'asdkjfh');
      await tester.tap(find.text('Bestand analysieren'));
      await tester.pumpAndSettle();

      expect(find.text('Keine sicheren Lebensmittel erkannt.'), findsOneWidget);
      expect(find.text('Alles übernehmen'), findsNothing);
    });

    testWidgets('an ApiException renders its safe user message', (tester) async {
      final repo = FakeInventoryRepository()
        ..failWith = const ApiException(message: 'Ups, das hat nicht geklappt.', statusCode: 500);
      await tester.pumpWidget(buildTestApp(repo));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Eier');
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

      await tester.enterText(find.byType(TextField).first, 'Eier');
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

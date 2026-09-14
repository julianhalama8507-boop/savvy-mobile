/// Tests for SPEC-024's unified Purchase Capture Draft state
/// (`PurchaseDraftController`, `PurchaseDraft`, `PurchaseDraftLine`).
///
/// Mirrors `test/barcode_purchase_flow_test.dart`'s pattern: a hand-written
/// fake repository (no mocking framework), a bare `ProviderContainer` with
/// only the providers this controller actually reads overridden, and direct
/// assertions on controller state / recorded repository calls.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';

class _RecordingPurchasesRepository implements PurchasesRepository {
  final List<Map<String, dynamic>> extractCalls = [];
  final List<Map<String, dynamic>> confirmCalls = [];

  ReceiptDraftResult? nextReceiptResult;
  Object? nextReceiptError;

  PurchaseConfirmResult? nextConfirmResult;
  Object? nextConfirmError;

  @override
  Future<ReceiptDraftResult> extractReceiptDraft(
    String workspaceId, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    extractCalls.add({
      'workspaceId': workspaceId,
      'bytesLength': bytes.length,
      'filename': filename,
      'contentType': contentType,
    });
    if (nextReceiptError != null) throw nextReceiptError!;
    return nextReceiptResult!;
  }

  @override
  Future<PurchaseConfirmResult> confirmPurchase(
    String workspaceId,
    PurchaseDraft draft,
  ) async {
    confirmCalls.add({
      'workspaceId': workspaceId,
      'body': draft.toConfirmRequestJson(),
    });
    if (nextConfirmError != null) throw nextConfirmError!;
    return nextConfirmResult!;
  }
}

ProviderContainer _buildContainer(_RecordingPurchasesRepository repo) {
  final container = ProviderContainer(
    overrides: [
      purchasesRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    ],
  );
  addTearDown(container.dispose);
  // purchaseDraftControllerProvider is AutoDispose — in the real app it is
  // kept alive by PurchaseCaptureScreen's own `ref.watch`. A bare
  // `container.read()` here does not hold that same subscription, so
  // without an explicit listener the provider can be disposed (losing
  // state) during confirm()'s `await syncAllDomains(ref)`, which in this
  // test environment hits real (failing/slow) network calls for the other
  // four domain controllers. This listener simulates the screen's watch.
  container.listen(purchaseDraftControllerProvider, (previous, next) {});
  return container;
}

ReceiptDraftLineCandidate _candidate({
  String rawText = 'Vollmilch 1L',
  String? itemName = 'Vollmilch 1L',
  double? quantity = 1,
  String? unit,
  double? lineTotal = 1.19,
  String kind = 'product',
  String confidence = 'high',
  String? exclusionReason,
}) =>
    ReceiptDraftLineCandidate(
      rawText: rawText,
      itemName: itemName,
      quantity: quantity,
      unit: unit,
      lineTotal: lineTotal,
      barcode: null,
      isFood: true,
      kind: kind,
      exclusionReason: exclusionReason,
      confidence: confidence,
    );

void main() {
  group('PurchaseDraft.canConfirm', () {
    test('empty draft cannot confirm', () {
      const draft = PurchaseDraft(lines: [], idempotencyKey: 'k');
      expect(draft.canConfirm, isFalse);
    });

    test('a single ready product line can confirm', () {
      final draft = PurchaseDraft(
        lines: [
          const PurchaseDraftLine(
            id: '1',
            source: PurchaseLineSource.manual,
            itemName: 'Milch',
            amount: 1,
            unit: 'l',
          ),
        ],
        idempotencyKey: 'k',
      );
      expect(draft.canConfirm, isTrue);
    });

    test('a needs-review line blocks confirmation', () {
      final draft = PurchaseDraft(
        lines: [
          const PurchaseDraftLine(
            id: '1',
            source: PurchaseLineSource.receipt,
            rawText: '???',
            kind: PurchaseLineKind.needsReview,
          ),
        ],
        idempotencyKey: 'k',
      );
      expect(draft.canConfirm, isFalse);
    });

    test('an excluded line never blocks confirmation and is never included', () {
      final draft = PurchaseDraft(
        lines: [
          const PurchaseDraftLine(
            id: '1',
            source: PurchaseLineSource.receipt,
            rawText: 'PFAND',
            kind: PurchaseLineKind.excluded,
          ),
          const PurchaseDraftLine(
            id: '2',
            source: PurchaseLineSource.manual,
            itemName: 'Milch',
            amount: 1,
            unit: 'l',
          ),
        ],
        idempotencyKey: 'k',
      );
      expect(draft.canConfirm, isTrue);
      expect(draft.includedLines.map((l) => l.id), ['2']);
    });

    test('a user override rescues an excluded line back into review/inclusion', () {
      const line = PurchaseDraftLine(
        id: '1',
        source: PurchaseLineSource.receipt,
        rawText: 'PFAND',
        kind: PurchaseLineKind.excluded,
      );
      final rescued = line.copyWith(userInclusionOverride: true);
      expect(rescued.isExcluded, isFalse);
      // Still needs review: no itemName/amount/unit was ever filled in.
      expect(rescued.needsReview, isTrue);
    });

    test('a user override excludes an otherwise-ready product line', () {
      const line = PurchaseDraftLine(
        id: '1',
        source: PurchaseLineSource.manual,
        itemName: 'Milch',
        amount: 1,
        unit: 'l',
      );
      final excluded = line.copyWith(userInclusionOverride: false);
      expect(excluded.isExcluded, isTrue);
    });
  });

  group('PurchaseDraftLine.toConfirmedLineJson', () {
    test('never leaks draft-only provenance fields onto the wire', () {
      const line = PurchaseDraftLine(
        id: 'local-1',
        source: PurchaseLineSource.receipt,
        rawText: 'Vollmilch 1L',
        itemName: 'Vollmilch 1L',
        amount: 1,
        unit: 'l',
        lineTotal: 1.19,
        isFood: true,
        kind: PurchaseLineKind.product,
        confidence: PurchaseLineConfidence.high,
      );
      final json = line.toConfirmedLineJson();
      expect(json.keys, isNot(contains('kind')));
      expect(json.keys, isNot(contains('confidence')));
      expect(json.keys, isNot(contains('raw_text')));
      expect(json.keys, isNot(contains('id')));
      expect(json['item_name'], 'Vollmilch 1L');
      expect(json['amount'], 1);
      expect(json['unit'], 'l');
      expect(json['line_total'], 1.19);
      expect(json['is_food'], true);
    });

    test('household ownership request fragment matches the default (unowned)', () {
      const line = PurchaseDraftLine(
        id: '1',
        source: PurchaseLineSource.manual,
        itemName: 'Milch',
        amount: 1,
        unit: 'l',
      );
      final json = line.toConfirmedLineJson();
      expect(json['household_owned'], true);
      expect(json.containsKey('owner_id'), isFalse);
      expect(json['visibility_tag'], 'household');
    });
  });

  group('PurchaseDraftController.startReceiptExtraction', () {
    test('successful extraction adds classified lines to the draft', () async {
      final repo = _RecordingPurchasesRepository()
        ..nextReceiptResult = ReceiptDraftResult(
          lines: [
            _candidate(rawText: 'Vollmilch 1L', kind: 'product'),
            _candidate(
              rawText: 'PFAND',
              itemName: null,
              quantity: null,
              lineTotal: 0.25,
              kind: 'excluded',
              exclusionReason: 'deposit',
            ),
            _candidate(
              rawText: '???',
              itemName: null,
              quantity: null,
              lineTotal: null,
              kind: 'needs_review',
              confidence: 'low',
            ),
          ],
          merchant: 'REWE',
          occurredAtHint: '12.03.2026',
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-1',
        );
      final container = _buildContainer(repo);

      await container
          .read(purchaseDraftControllerProvider.notifier)
          .startReceiptExtraction(bytes: [1, 2, 3], filename: 'r.jpg', contentType: 'image/jpeg');

      final state = container.read(purchaseDraftControllerProvider);
      expect(state.receiptStatus, ReceiptExtractionStatus.ok);
      expect(state.draft.lines, hasLength(3));
      expect(state.draft.merchant, 'REWE');
      expect(state.draft.occurredAtHint, '12.03.2026');

      final byText = {for (final l in state.draft.lines) l.rawText: l};
      expect(byText['Vollmilch 1L']!.kind, PurchaseLineKind.product);
      expect(byText['PFAND']!.kind, PurchaseLineKind.excluded);
      expect(byText['PFAND']!.isExcluded, isTrue);
      expect(byText['???']!.kind, PurchaseLineKind.needsReview);
      expect(byText['???']!.needsReview, isTrue);

      expect(repo.extractCalls, hasLength(1));
      expect(repo.extractCalls.single['workspaceId'], 'ws-1');
    });

    test('unavailable extraction adds zero lines and never fabricates a receipt', () async {
      final repo = _RecordingPurchasesRepository()
        ..nextReceiptResult = const ReceiptDraftResult(
          lines: [],
          merchant: null,
          occurredAtHint: null,
          status: 'unavailable',
          provider: 'unavailable',
          degraded: true,
          errorCode: 'ai_disabled',
          requestId: 'req-2',
        );
      final container = _buildContainer(repo);

      await container
          .read(purchaseDraftControllerProvider.notifier)
          .startReceiptExtraction(bytes: [1], filename: 'r.jpg', contentType: 'image/jpeg');

      final state = container.read(purchaseDraftControllerProvider);
      expect(state.receiptStatus, ReceiptExtractionStatus.unavailable);
      expect(state.draft.lines, isEmpty);
      expect(state.receiptMessage, isNotNull);
    });
  });

  group('PurchaseDraftController barcode input', () {
    test('a new barcode adds one product line', () {
      final container = _buildContainer(_RecordingPurchasesRepository());
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier',
        amount: 1,
        unit: 'Pkg',
        lineTotal: 2.99,
        barcode: '4000417025005',
      );

      final lines = container.read(purchaseDraftControllerProvider).draft.lines;
      expect(lines, hasLength(1));
      expect(lines.single.amount, 1);
      expect(lines.single.lineTotal, 2.99);
    });

    test('scanning the same barcode+unit again increments amount, not duplicates', () {
      final container = _buildContainer(_RecordingPurchasesRepository());
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier',
        amount: 1,
        unit: 'Pkg',
        lineTotal: 2.99,
        barcode: '4000417025005',
      );
      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier',
        amount: 1,
        unit: 'Pkg',
        lineTotal: 2.99,
        barcode: '4000417025005',
      );

      final lines = container.read(purchaseDraftControllerProvider).draft.lines;
      expect(lines, hasLength(1));
      expect(lines.single.amount, 2);
      expect(lines.single.lineTotal, closeTo(5.98, 0.001));
    });

    test('a combined total reverts to honestly unknown when one scan lacked a price', () {
      final container = _buildContainer(_RecordingPurchasesRepository());
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier',
        amount: 1,
        unit: 'Pkg',
        lineTotal: 2.99,
        barcode: '4000417025005',
      );
      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier',
        amount: 1,
        unit: 'Pkg',
        lineTotal: null,
        barcode: '4000417025005',
      );

      final lines = container.read(purchaseDraftControllerProvider).draft.lines;
      expect(lines, hasLength(1));
      expect(lines.single.amount, 2);
      expect(lines.single.lineTotal, isNull);
    });

    test('a different barcode never merges into an existing line', () {
      final container = _buildContainer(_RecordingPurchasesRepository());
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      controller.addOrIncrementBarcodeLine(
        itemName: 'Bio-Eier', amount: 1, unit: 'Pkg', barcode: '111',
      );
      controller.addOrIncrementBarcodeLine(
        itemName: 'Vollmilch', amount: 1, unit: 'l', barcode: '222',
      );

      expect(container.read(purchaseDraftControllerProvider).draft.lines, hasLength(2));
    });
  });

  group('PurchaseDraftController idempotency key discipline', () {
    test('a manual line edit regenerates the idempotency key', () {
      final container = _buildContainer(_RecordingPurchasesRepository());
      final controller = container.read(purchaseDraftControllerProvider.notifier);
      final keyBefore = container.read(purchaseDraftControllerProvider).draft.idempotencyKey;

      controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l');

      final keyAfter = container.read(purchaseDraftControllerProvider).draft.idempotencyKey;
      expect(keyAfter, isNot(keyBefore));
    });

    test('a failed confirm retry (no edit) reuses the same idempotency key', () async {
      final repo = _RecordingPurchasesRepository()..nextConfirmError = Exception('boom');
      final container = _buildContainer(repo);
      final controller = container.read(purchaseDraftControllerProvider.notifier);
      controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l');
      final keyAfterAdd = container.read(purchaseDraftControllerProvider).draft.idempotencyKey;

      await controller.confirm();
      expect(container.read(purchaseDraftControllerProvider).submitError, isNotNull);
      final keyAfterFailedConfirm =
          container.read(purchaseDraftControllerProvider).draft.idempotencyKey;

      expect(keyAfterFailedConfirm, keyAfterAdd);
      expect(repo.confirmCalls, hasLength(1));

      repo.nextConfirmError = null;
      repo.nextConfirmResult = PurchaseConfirmResult(
        id: 'p1',
        workspaceId: 'ws-1',
        occurredAt: DateTime.now(),
        lines: const [],
        replayed: false,
      );
      await controller.confirm();

      expect(repo.confirmCalls, hasLength(2));
      // Same logical confirmation -> same idempotency key on the retry.
      expect(repo.confirmCalls[1]['body']['idempotency_key'], keyAfterAdd);
      expect(repo.confirmCalls[0]['body']['idempotency_key'], keyAfterAdd);
    });
  });

  group('PurchaseDraftController.confirm', () {
    test('excluded lines are never sent in the confirm request body', () async {
      final repo = _RecordingPurchasesRepository()
        ..nextConfirmResult = PurchaseConfirmResult(
          id: 'p1',
          workspaceId: 'ws-1',
          occurredAt: DateTime.now(),
          lines: const [],
          replayed: false,
        );
      final container = _buildContainer(repo);
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l');
      controller.addManualLine(itemName: 'Pfand', amount: 1, unit: 'Stk');
      final excludedId = container.read(purchaseDraftControllerProvider).draft.lines.last.id;
      controller.setLineIncluded(excludedId, false);

      await controller.confirm();

      final body = repo.confirmCalls.single['body'] as Map<String, dynamic>;
      final lines = body['lines'] as List<dynamic>;
      expect(lines, hasLength(1));
      expect(lines.single['item_name'], 'Milch');
    });

    test('does not call the backend when the draft cannot confirm', () async {
      final repo = _RecordingPurchasesRepository();
      final container = _buildContainer(repo);
      final controller = container.read(purchaseDraftControllerProvider.notifier);

      final result = await controller.confirm();

      expect(result, isNull);
      expect(repo.confirmCalls, isEmpty);
    });

    test('a successful confirm populates confirmResult with the real backend counts', () async {
      final repo = _RecordingPurchasesRepository()
        ..nextConfirmResult = PurchaseConfirmResult(
          id: 'p1',
          workspaceId: 'ws-1',
          merchant: 'REWE',
          occurredAt: DateTime.now(),
          lines: const [
            PurchaseConfirmedLine(
              id: 'l1',
              itemName: 'Milch',
              inventoryItemId: 42,
              fulfilledShoppingListItemId: 7,
            ),
            PurchaseConfirmedLine(
              id: 'l2',
              itemName: 'Butter',
              inventoryItemId: 43,
              fulfilledShoppingListItemId: null,
            ),
          ],
          foodExpenseId: 'fe-1',
          foodExpenseAmount: 12.34,
          replayed: false,
        );
      final container = _buildContainer(repo);
      final controller = container.read(purchaseDraftControllerProvider.notifier);
      controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l');

      final result = await controller.confirm();

      expect(result, isNotNull);
      expect(result!.inventoryItemsCreated, 2);
      expect(result.shoppingItemsFulfilled, 1);
      expect(result.foodExpenseAmount, 12.34);
      expect(container.read(purchaseDraftControllerProvider).confirmResult, isNotNull);
    });
  });

  group('PurchaseDraft finance opt-in', () {
    test('hasConfirmableFoodTotal is false with no priced food line', () {
      final draft = PurchaseDraft(
        lines: [
          const PurchaseDraftLine(
            id: '1',
            source: PurchaseLineSource.manual,
            itemName: 'Spülmittel',
            amount: 1,
            unit: 'Stk',
            isFood: false,
          ),
        ],
        idempotencyKey: 'k',
      );
      expect(draft.hasConfirmableFoodTotal, isFalse);
    });

    test('hasConfirmableFoodTotal is true once a food line has a known price', () {
      final draft = PurchaseDraft(
        lines: [
          const PurchaseDraftLine(
            id: '1',
            source: PurchaseLineSource.manual,
            itemName: 'Milch',
            amount: 1,
            unit: 'l',
            lineTotal: 1.19,
            isFood: true,
          ),
        ],
        idempotencyKey: 'k',
      );
      expect(draft.hasConfirmableFoodTotal, isTrue);
    });

    test('finance opt-in never sends a client-computed amount', () async {
      final repo = _RecordingPurchasesRepository()
        ..nextConfirmResult = PurchaseConfirmResult(
          id: 'p1',
          workspaceId: 'ws-1',
          occurredAt: DateTime.now(),
          lines: const [],
          replayed: false,
        );
      final container = _buildContainer(repo);
      final controller = container.read(purchaseDraftControllerProvider.notifier);
      controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l', lineTotal: 1.19, isFood: true);
      controller.setFinanceOptIn(true);
      controller.setFinanceSplit(split: const EqualSplitInput(['m1', 'm2']));

      await controller.confirm();

      final body = repo.confirmCalls.single['body'] as Map<String, dynamic>;
      final finance = body['finance'] as Map<String, dynamic>;
      expect(finance.containsKey('amount'), isFalse);
      expect(finance['split'], {'mode': 'equal', 'participant_member_ids': ['m1', 'm2']});
    });
  });
}

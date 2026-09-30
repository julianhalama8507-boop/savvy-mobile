import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';

import 'support/fake_analytics.dart';
import 'support/fake_availability_controller.dart';

/// SPEC-028: `capture_draft_ready`/`capture_confirmed`/`capture_failed`
/// instrumentation. A small dedicated fake — deliberately not shared with
/// `purchase_draft_controller_test.dart`'s private `_RecordingPurchasesRepository`,
/// which is file-private there.
class _FakePurchasesRepository implements PurchasesRepository {
  @override
  Future<List<ReceiptMemoryHit>> lookupReceiptMemory(
    String workspaceId, {
    String? merchant,
    required List<PurchaseDraftLine> lines,
  }) async =>
      const [];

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
    if (nextReceiptError != null) throw nextReceiptError!;
    return nextReceiptResult!;
  }

  @override
  Future<PurchaseConfirmResult> confirmPurchase(String workspaceId, PurchaseDraft draft) async {
    if (nextConfirmError != null) throw nextConfirmError!;
    return nextConfirmResult!;
  }
}

/// A trivial always-succeeding stub — this file is about the PURCHASE
/// CAPTURE flow, not Today's own semantics (see `today_analytics_mirror_test.dart`
/// for that). Without this override, `syncAllDomains`'s Today leg would be
/// the FIRST-EVER touch of `todayControllerProvider` in this isolated test
/// container, triggering `TodayController.build()` against the same
/// refused-port `ApiClient` below — a real `recoverable_error(today)`
/// emission that would be correct in isolation, but is an artifact of this
/// test's isolation, not of production (there, `TodayScreen`'s persistent
/// `PageView` + `AutomaticKeepAliveClientMixin` tab — see `world_shell.dart`
/// — always already has `todayControllerProvider` alive before any
/// `syncAllDomains` call could ever reach it fresh).
class _StubTodayRepository implements TodayRepository {
  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async =>
      TodayResponse.fromJson({
        'workspace_id': workspaceId,
        'date': '2026-01-01',
        'day_state': 'IN_PROGRESS',
        'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
        'next_best_action': null,
        'tiles': <dynamic>[],
        'macros': {
          'total': 0.0, 'goal': 2000, 'remaining': 2000.0, 'pct': 0.0, 'over': false,
          'carbs': 0.0, 'protein': 0.0, 'fat': 0.0,
          'carbs_goal': 200, 'protein_goal': 150, 'fat_goal': 67,
        },
        'plan': <dynamic>[],
      });

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> recordShown(String workspaceId, NextBestAction action,
          {required String idempotencyKey}) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> dismiss(String workspaceId, String exposureId, DismissReason reason) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> snooze(String workspaceId, String exposureId, SnoozeWindow window) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> sendFeedback(String workspaceId, String exposureId, {required bool positive}) =>
      throw UnimplementedError();
  @override
  Future<TodayActionAcceptResult> accept(String workspaceId, String exposureId, NextBestAction action) =>
      throw UnimplementedError();
}

ProviderContainer _buildContainer(_FakePurchasesRepository repo) {
  final container = ProviderContainer(overrides: [
    purchasesRepositoryProvider.overrideWithValue(repo),
    activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    todayRepositoryProvider.overrideWithValue(_StubTodayRepository()),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    // confirm() calls syncAllDomains(ref) after firing capture_confirmed —
    // pointed at a reserved, always-refused port (same pattern as
    // today_controller_exposure_test.dart) so those OTHER domains' real
    // network calls fail fast and are swallowed by their own
    // AsyncValue.guard, rather than producing incidental
    // RecoverableErrorEvents from a slow/ambiguous real endpoint.
    apiClientProvider.overrideWithValue(
      ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
    ),
  ]);
  addTearDown(container.dispose);
  // See purchase_draft_controller_test.dart's identical comment: confirm()
  // calls syncAllDomains(ref), which needs this AutoDispose provider kept
  // alive across that await.
  container.listen(purchaseDraftControllerProvider, (previous, next) {});
  return container;
}

void main() {
  late FakeAnalytics fake;

  setUp(() => analytics = fake = FakeAnalytics());
  tearDown(() => analytics = const NoOpAnalytics());

  test('capture_draft_ready fires only when receipt extraction produces a '
      'reviewable line', () async {
    final repo = _FakePurchasesRepository()
      ..nextReceiptResult = const ReceiptDraftResult(
        lines: [
          ReceiptDraftLineCandidate(
            rawText: 'Milch',
            itemName: 'Milch',
            quantity: 1,
            unit: 'l',
            lineTotal: 1.19,
            isFood: true,
            kind: 'product',
            confidence: 'high',
          ),
        ],
        status: 'ok',
        provider: 'test-provider',
        degraded: false,
        requestId: 'req-1',
      );
    final container = _buildContainer(repo);
    final controller = container.read(purchaseDraftControllerProvider.notifier);

    await controller.startReceiptExtraction(bytes: const [1, 2, 3], filename: 'r.jpg', contentType: 'image/jpeg');

    expect(fake.captured, contains(isA<CaptureDraftReady>()));
  });

  test('an unavailable receipt gateway response never fires capture_draft_ready', () async {
    final repo = _FakePurchasesRepository()
      ..nextReceiptResult = const ReceiptDraftResult(
        lines: [],
        status: 'unavailable',
        provider: 'test-provider',
        degraded: true,
        errorCode: 'ai_disabled',
        requestId: 'req-2',
      );
    final container = _buildContainer(repo);
    final controller = container.read(purchaseDraftControllerProvider.notifier);

    await controller.startReceiptExtraction(bytes: const [1], filename: 'r.jpg', contentType: 'image/jpeg');

    expect(fake.captured.whereType<CaptureDraftReady>(), isEmpty);
  });

  test('capture_confirmed fires only after the canonical purchase creation '
      'succeeds', () async {
    final repo = _FakePurchasesRepository()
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

    await controller.confirm();

    expect(fake.captured.whereType<CaptureConfirmed>(), hasLength(1));
  });

  test('a failed confirmation fires capture_failed(stage: confirmation), '
      'never capture_confirmed', () async {
    final repo = _FakePurchasesRepository()..nextConfirmError = Exception('backend down');
    final container = _buildContainer(repo);
    final controller = container.read(purchaseDraftControllerProvider.notifier);
    controller.addManualLine(itemName: 'Milch', amount: 1, unit: 'l');

    await controller.confirm();

    expect(fake.captured.whereType<CaptureConfirmed>(), isEmpty);
    final failed = fake.captured.whereType<CaptureFailed>().single;
    expect(failed.stage, CaptureFailureStage.confirmation);
    expect(failed.reason, CaptureFailureReason.unknown);
  });

  test('a failed receipt extraction fires capture_failed(stage: '
      'receipt_extraction)', () async {
    final repo = _FakePurchasesRepository()
      ..nextReceiptError = const ApiException(message: 'x', isConnectionError: true);
    final container = _buildContainer(repo);
    final controller = container.read(purchaseDraftControllerProvider.notifier);

    await controller.startReceiptExtraction(bytes: const [1], filename: 'r.jpg', contentType: 'image/jpeg');

    final failed = fake.captured.whereType<CaptureFailed>().single;
    expect(failed.stage, CaptureFailureStage.receiptExtraction);
    expect(failed.reason, CaptureFailureReason.offlineOrConnection);
  });

  test('an unavailable receipt gateway response ALSO fires capture_failed '
      '(stage: receipt_extraction) — this is the metric-undercounting bug '
      'this hardening pass fixes', () async {
    final repo = _FakePurchasesRepository()
      ..nextReceiptResult = const ReceiptDraftResult(
        lines: [],
        status: 'unavailable',
        provider: 'test-provider',
        degraded: true,
        errorCode: 'ai_timeout',
        requestId: 'req-3',
      );
    final container = _buildContainer(repo);
    final controller = container.read(purchaseDraftControllerProvider.notifier);

    await controller.startReceiptExtraction(bytes: const [1], filename: 'r.jpg', contentType: 'image/jpeg');

    final failed = fake.captured.whereType<CaptureFailed>().single;
    expect(failed.stage, CaptureFailureStage.receiptExtraction);
    expect(failed.reason, CaptureFailureReason.timeout);
  });

  test('capture_failed never carries the backend detail/exception text', () {
    const event = CaptureFailed(stage: CaptureFailureStage.confirmation, reason: CaptureFailureReason.server);
    expect(event.properties, {'stage': 'confirmation', 'reason': 'server'});
  });

  test('SPEC-028 hardening regression: an unrelated background domain-sync '
      'failure (syncAllDomains, after a successful confirm) never emits '
      'recoverable_error — ApiClient no longer auto-emits analytics from '
      'its generic error-mapping chokepoint', () async {
    final repo = _FakePurchasesRepository()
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

    // confirm() succeeds, then calls syncAllDomains(ref) — every OTHER
    // domain controller's refresh() hits the refused-port ApiClient above
    // and fails. None of that may ever appear as recoverable_error.
    await controller.confirm();

    expect(fake.captured.whereType<RecoverableErrorEvent>(), isEmpty);
  });
}

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/data/receipt_image_policy.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/purchases/widgets/purchase_capture_screen.dart';

import 'receipt_image_policy_test.dart' show jpeg;
import 'support/fake_session_controller.dart';

/// The state machine every user-triggered AI flow must follow:
///   IDLE -> PENDING (immediately, local to the flow, navigation stays usable)
///        -> SUCCESS (pending replaced by the result)  |  ERROR (pending gone,
///           human message, retry possible, no raw exception) - never stuck.
/// Voice is covered by voice_capture_zone_test (pending visible the moment the
/// finger lifts, applied/failed/unavailable/timeout, no stale busy state) and
/// the AI nutrition log by ai_log_sheet_test; this file covers the product
/// photo / receipt recognition path.
class _Picker implements ReceiptImagePicker {
  @override
  Future<PickedReceiptImage?> pick(ImageSource source) async =>
      PickedReceiptImage(
        bytes: jpeg(width: 1800, height: 2400),
        filename: 'bon.jpg',
        mimeType: 'image/jpeg',
      );
}

class _Purchases implements PurchasesRepository {
  Completer<ReceiptDraftResult>? gate;
  Object? failWith;
  int calls = 0;

  @override
  Future<ReceiptDraftResult> extractReceiptDraft(
    String workspaceId, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) {
    calls++;
    final failure = failWith;
    if (failure != null) return Future.error(failure);
    return gate!.future;
  }

  @override
  Future<List<ReceiptMemoryHit>> lookupReceiptMemory(
    String workspaceId, {
    String? merchant,
    required List<PurchaseDraftLine> lines,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ReceiptDraftResult _ok() => const ReceiptDraftResult(
  lines: [
    ReceiptDraftLineCandidate(
      rawText: 'HAFERMILCH 1L',
      itemName: 'Hafermilch',
      quantity: 1,
      unit: 'l',
      lineTotal: 1.19,
      isFood: true,
      kind: 'product',
      confidence: 'high',
    ),
  ],
  status: 'ok',
  provider: 'openai',
  degraded: false,
  requestId: 'r',
);

ReceiptDraftResult _unavailable() => const ReceiptDraftResult(
  lines: [],
  status: 'unavailable',
  provider: 'unavailable',
  degraded: true,
  errorCode: 'ai_timeout',
  requestId: 'r',
);

Future<(ProviderContainer, _Purchases)> _open(
  WidgetTester tester, {
  void Function(_Purchases)? configure,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final purchases = _Purchases()..gate = Completer();
  configure?.call(purchases);
  final container = ProviderContainer(
    overrides: [
      fakeSessionOverride,
      receiptImagePickerProvider.overrideWithValue(_Picker()),
      purchasesRepositoryProvider.overrideWithValue(purchases),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  container.listen(purchaseDraftControllerProvider, (_, _) {});
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  key: const Key('home-open'),
                  onPressed:
                      () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder:
                              (_) => const PurchaseCaptureScreen(
                                initialPhoto: ImageSource.camera,
                              ),
                        ),
                      ),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('home-open')));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return (container, purchases);
}

ReceiptExtractionStatus _status(ProviderContainer c) =>
    c.read(purchaseDraftControllerProvider).receiptStatus;

void main() {
  testWidgets(
    'PENDING shows at once, stays local to the screen and leaves navigation usable',
    (tester) async {
      final (container, purchases) = await _open(tester);

      expect(purchases.calls, 1);
      expect(_status(container), ReceiptExtractionStatus.loading);
      expect(find.text('Kassenbon wird erkannt …'), findsOneWidget);
      // Not a blocking surface: the AppBar (back) is there and no modal barrier.
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(ModalBarrier).evaluate().length, lessThanOrEqualTo(1));
      expect(find.byType(BackButton), findsOneWidget);
      expect(
        find.text('Kassenbon fotografieren'),
        findsNothing,
        reason: 'no second submit while one is in flight',
      );

      purchases.gate!.complete(_ok());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('SUCCESS replaces the pending state with the reviewable result', (
    tester,
  ) async {
    final (container, purchases) = await _open(tester);

    purchases.gate!.complete(_ok());
    await tester.pumpAndSettle();

    expect(_status(container), ReceiptExtractionStatus.ok);
    expect(find.text('Kassenbon wird erkannt …'), findsNothing);
    expect(find.text('Hafermilch'), findsWidgets);
  });

  testWidgets(
    'UNAVAILABLE removes the pending state, explains it and offers a retry',
    (tester) async {
      final (container, purchases) = await _open(tester);

      purchases.gate!.complete(_unavailable());
      await tester.pumpAndSettle();

      expect(_status(container), ReceiptExtractionStatus.unavailable);
      expect(find.text('Kassenbon wird erkannt …'), findsNothing);
      expect(find.textContaining('zu lange gedauert'), findsOneWidget);
      expect(find.text('Kassenbon fotografieren'), findsOneWidget);
      expect(
        container.read(purchaseDraftControllerProvider).draft.lines,
        isEmpty,
        reason: 'a failed provider never creates a receipt',
      );
    },
  );

  testWidgets('ERROR hides the raw exception and never stays stuck', (
    tester,
  ) async {
    final (container, purchases) = await _open(
      tester,
      configure: (p) => p.failWith = StateError('socket 10.0.0.7 exploded'),
    );
    await tester.pumpAndSettle();

    expect(_status(container), ReceiptExtractionStatus.error);
    expect(find.text('Kassenbon wird erkannt …'), findsNothing);
    expect(find.textContaining('socket'), findsNothing);
    expect(find.textContaining('StateError'), findsNothing);
    expect(
      find.textContaining('konnte nicht verarbeitet werden'),
      findsOneWidget,
    );
    expect(find.text('Kassenbon fotografieren'), findsOneWidget);
    expect(
      container.read(purchaseDraftControllerProvider).draft.lines,
      isEmpty,
    );

    // Retry is possible and leaves the error behind.
    purchases.failWith = null;
    purchases.gate = Completer()..complete(_ok());
    await tester.tap(find.text('Kassenbon fotografieren'));
    await tester.pumpAndSettle();
    expect(_status(container), ReceiptExtractionStatus.ok);
    expect(purchases.calls, 2);
  });

  testWidgets(
    'a second photo while one is processing is not a second request',
    (tester) async {
      final (container, purchases) = await _open(tester);

      await container
          .read(purchaseDraftControllerProvider.notifier)
          .startReceiptExtraction(
            bytes: Uint8List.fromList(List.filled(10, 1)),
            filename: 'x.jpg',
            contentType: 'image/jpeg',
          );

      expect(purchases.calls, 1, reason: 'single-flight on the client too');
      purchases.gate!.complete(_ok());
      await tester.pumpAndSettle();
    },
  );
}

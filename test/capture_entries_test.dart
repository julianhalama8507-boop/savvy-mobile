import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/features/capture/capture_zone.dart';
import 'package:savvy/features/capture/product_capture_sheet.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/data/receipt_image_policy.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/widgets/purchase_capture_screen.dart';

import 'receipt_image_policy_test.dart' show jpeg;
import 'support/fake_session_controller.dart';
import 'support/fake_voice.dart';

class _Picker implements ReceiptImagePicker {
  _Picker(this.bytes);

  final Uint8List bytes;
  final List<ImageSource> sources = [];

  @override
  Future<PickedReceiptImage?> pick(ImageSource source) async {
    sources.add(source);
    return PickedReceiptImage(
      bytes: bytes,
      filename: 'bon.jpg',
      mimeType: 'image/jpeg',
    );
  }
}

class _Purchases implements PurchasesRepository {
  final List<({int length, String type})> extracted = [];

  @override
  Future<ReceiptDraftResult> extractReceiptDraft(
    String workspaceId, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    extracted.add((length: bytes.length, type: contentType));
    return const ReceiptDraftResult(
      lines: [],
      status: 'ok',
      provider: 'openai',
      degraded: false,
      requestId: 'r',
    );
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

Future<(_Picker, _Purchases)> _pump(
  WidgetTester tester, {
  Uint8List? photo,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final picker = _Picker(photo ?? jpeg(width: 1800, height: 2400));
  final purchases = _Purchases();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        fakeSessionOverride,
        audioRecorderBackendProvider.overrideWithValue(
          FakeAudioRecorderBackend(),
        ),
        receiptImagePickerProvider.overrideWithValue(picker),
        purchasesRepositoryProvider.overrideWithValue(purchases),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [Expanded(child: SizedBox.expand()), CaptureZone()],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (picker, purchases);
}

void main() {
  group('left entry: ONE product capture for photo, barcode and QR', () {
    testWidgets(
      'opens a single chooser in front of the existing implementations',
      (tester) async {
        await _pump(tester);

        await tester.tap(find.byKey(const Key('capture-product-button')));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byKey(const Key('product-capture-scan')), findsOneWidget);
        expect(find.byKey(const Key('product-capture-photo')), findsOneWidget);
        expect(find.text('Barcode oder QR-Code scannen'), findsOneWidget);
        expect(find.text('Produkt fotografieren'), findsOneWidget);
      },
    );

    testWidgets(
      '"photo" runs the existing photo capture, through the bounded picker, into a reviewable draft',
      (tester) async {
        final (picker, purchases) = await _pump(tester);

        await tester.tap(find.byKey(const Key('capture-product-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('product-capture-photo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
        expect(picker.sources, [ImageSource.camera]);
        expect(purchases.extracted, hasLength(1));
        expect(purchases.extracted.single.type, 'image/jpeg');
      },
    );

    test('QR codes use the SAME scanner: no format restriction anywhere', () {
      // mobile_scanner: an empty `formats` list means ALL supported formats
      // (QR included). The shared scanner view never narrows it.
      expect(MobileScannerController().formats, isEmpty);
      final source =
          File('lib/core/widgets/barcode_scanner_view.dart').readAsStringSync();
      expect(source.contains('formats:'), isFalse);
      expect(source.contains('BarcodeFormat.'), isFalse);
    });
  });

  group('right entry: the existing receipt capture', () {
    testWidgets('opens the purchase/receipt capture screen', (tester) async {
      await _pump(tester);

      await tester.tap(find.byKey(const Key('capture-receipt-button')));
      await tester.pumpAndSettle();

      expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
      expect(find.text('Einkauf erfassen'), findsWidgets);
    });

    testWidgets('an unreadably small photo is explained and never uploaded', (
      tester,
    ) async {
      final (_, purchases) = await _pump(
        tester,
        photo: jpeg(width: 320, height: 400),
      );

      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('product-capture-photo')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(purchases.extracted, isEmpty);
      expect(find.textContaining('zu klein'), findsWidgets);
    });

    testWidgets('an unsupported image type never reaches the provider', (
      tester,
    ) async {
      final (_, purchases) = await _pump(
        tester,
        photo: Uint8List.fromList('GIF89a'.codeUnits + List.filled(64, 0)),
      );

      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('product-capture-photo')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(purchases.extracted, isEmpty);
      expect(find.textContaining('nicht unterstützt'), findsWidgets);
    });
  });

  test('the product chooser exposes exactly two choices', () {
    expect(ProductCaptureChoice.values, [
      ProductCaptureChoice.scan,
      ProductCaptureChoice.photo,
    ]);
  });
}

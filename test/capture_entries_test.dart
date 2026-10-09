import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/core/widgets/barcode_scanner_view.dart';
import 'package:savvy/features/capture/capture_zone.dart';
import 'package:savvy/features/capture/product_code.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/data/receipt_image_policy.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/widgets/purchase_capture_screen.dart';

import 'receipt_image_policy_test.dart' show jpeg;
import 'support/fake_session_controller.dart';
import 'support/fake_voice.dart';

/// Build 3 - ONE TAP per capture control: the left control opens POLAWARE's own
/// barcode / QR scanner, the right control opens the receipt photo. There is
/// no chooser in front of either camera.

class _Picker implements ReceiptImagePicker {
  _Picker(this.bytes);

  final Uint8List bytes;
  final List<ImageSource> sources = [];

  /// The user backs out of the camera without taking a photo.
  bool cancel = false;

  @override
  Future<PickedReceiptImage?> pick(ImageSource source) async {
    sources.add(source);
    if (cancel) return null;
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

/// A camera-free stand-in for the scanner surface (the production seam).
class _Scanner {
  int built = 0;
  ValueChanged<String>? onDetect;
  VoidCallback? onCancel;

  Widget build(ValueChanged<String> detect, VoidCallback cancel) {
    built++;
    onDetect = detect;
    onCancel = cancel;
    return const ColoredBox(
      key: Key('fake-scanner'),
      color: Colors.black,
      child: SizedBox.expand(),
    );
  }
}

Future<(_Picker, _Purchases, _Scanner)> _pump(
  WidgetTester tester, {
  Uint8List? photo,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final picker = _Picker(photo ?? jpeg(width: 1800, height: 2400));
  final purchases = _Purchases();
  final scanner = _Scanner();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        fakeSessionOverride,
        audioRecorderBackendProvider.overrideWithValue(
          FakeAudioRecorderBackend(),
        ),
        receiptImagePickerProvider.overrideWithValue(picker),
        purchasesRepositoryProvider.overrideWithValue(purchases),
        barcodeScannerBuilderProvider.overrideWithValue(scanner.build),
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
  return (picker, purchases, scanner);
}

void main() {
  group('left control: one tap -> POLAWARE scanner', () {
    testWidgets('opens the internal scanner at once - no chooser, no sheet', (
      tester,
    ) async {
      final (picker, _, scanner) = await _pump(tester);

      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fake-scanner')), findsOneWidget);
      expect(scanner.built, greaterThanOrEqualTo(1));
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Barcode oder QR-Code scannen'), findsNothing);
      expect(find.text('Produkt fotografieren'), findsNothing);
      // The system camera / gallery is never involved in scanning.
      expect(picker.sources, isEmpty);
    });

    testWidgets('a double tap opens exactly ONE scanner', (tester) async {
      await _pump(tester);

      final control = find.byKey(const Key('capture-product-button'));
      await tester.tap(control);
      await tester.tap(control, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fake-scanner')), findsOneWidget);

      // One back leaves the scanner: there is no second route underneath.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fake-scanner')), findsNothing);
      expect(navigator.canPop(), isFalse);
    });

    testWidgets('cancel leaves the scanner and changes nothing', (
      tester,
    ) async {
      final (_, purchases, scanner) = await _pump(tester);
      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();

      scanner.onCancel!();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fake-scanner')), findsNothing);
      expect(find.byType(PurchaseCaptureScreen), findsNothing);
      expect(purchases.extracted, isEmpty);

      // The control works again afterwards.
      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fake-scanner')), findsOneWidget);
    });

    testWidgets('a QR code that is not a product is refused, not looked up', (
      tester,
    ) async {
      final (_, _, scanner) = await _pump(tester);
      await tester.tap(find.byKey(const Key('capture-product-button')));
      await tester.pumpAndSettle();

      scanner.onDetect!('https://example.com/irgendwas');
      await tester.pumpAndSettle();

      expect(find.text(kNotAProductCodeMessage), findsOneWidget);
      expect(find.byType(PurchaseCaptureScreen), findsNothing);
    });

    test(
      'the scanner view owns its camera: QR too, torch, lifecycle, guards',
      () {
        // mobile_scanner: an empty `formats` list means ALL supported formats
        // (QR included). The shared scanner view never narrows it.
        expect(MobileScannerController().formats, isEmpty);
        final source =
            File(
              'lib/core/widgets/barcode_scanner_view.dart',
            ).readAsStringSync();
        expect(source.contains('formats:'), isFalse);
        expect(source.contains('BarcodeFormat.'), isFalse);
        // The camera is stopped with the app lifecycle and released on dispose,
        // a decoded code is handled once, and never after the view is gone.
        expect(source, contains('WidgetsBindingObserver'));
        expect(source, contains('_controller.dispose()'));
        expect(source, contains('_controller.stop()'));
        expect(source, contains('toggleTorch'));
        expect(
          source,
          contains('if (_handled || _disposed || !mounted) return;'),
        );
      },
    );

    test('no chooser exists in front of the capture controls any more', () {
      expect(
        File('lib/features/capture/product_capture_sheet.dart').existsSync(),
        isFalse,
      );
      final zone =
          File('lib/features/capture/capture_zone.dart').readAsStringSync();
      expect(zone.contains('showModalBottomSheet'), isFalse);
      expect(zone.contains('showProductCaptureSheet'), isFalse);
    });
  });

  group('right control: one tap -> receipt photo', () {
    testWidgets('goes straight to the camera and into a reviewable draft', (
      tester,
    ) async {
      final (picker, purchases, _) = await _pump(tester);

      await tester.tap(find.byKey(const Key('capture-receipt-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // No intermediate source menu had to be tapped.
      expect(picker.sources, [ImageSource.camera]);
      expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
      expect(purchases.extracted, hasLength(1));
      expect(purchases.extracted.single.type, 'image/jpeg');
    });

    testWidgets('a double tap takes ONE photo flow', (tester) async {
      final (picker, purchases, _) = await _pump(tester);

      final control = find.byKey(const Key('capture-receipt-button'));
      await tester.tap(control);
      await tester.tap(control, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(picker.sources, hasLength(1));
      expect(purchases.extracted, hasLength(1));
      expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
    });

    testWidgets(
      'backing out of the camera leaves the quiet secondary paths, uploads nothing',
      (tester) async {
        final (picker, purchases, _) = await _pump(tester);
        picker.cancel = true;

        await tester.tap(find.byKey(const Key('capture-receipt-button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(purchases.extracted, isEmpty);
        expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
        // Gallery import, barcode and manual entry stay available - beneath
        // the primary action, never in front of it.
        expect(find.text('Aus Galerie wählen'), findsOneWidget);
        expect(find.text('Barcode scannen'), findsOneWidget);
        expect(find.text('Manuell erfassen'), findsOneWidget);

        picker.cancel = false;
        await tester.tap(find.text('Aus Galerie wählen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(picker.sources, [ImageSource.camera, ImageSource.gallery]);
        expect(purchases.extracted, hasLength(1));
      },
    );

    testWidgets('an unreadably small photo is explained and never uploaded', (
      tester,
    ) async {
      final (_, purchases, _) = await _pump(
        tester,
        photo: jpeg(width: 320, height: 400),
      );

      await tester.tap(find.byKey(const Key('capture-receipt-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(purchases.extracted, isEmpty);
      expect(find.textContaining('zu klein'), findsWidgets);
    });

    testWidgets('an unsupported image type never reaches the provider', (
      tester,
    ) async {
      final (_, purchases, _) = await _pump(
        tester,
        photo: Uint8List.fromList('GIF89a'.codeUnits + List.filled(64, 0)),
      );

      await tester.tap(find.byKey(const Key('capture-receipt-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(purchases.extracted, isEmpty);
      expect(find.textContaining('nicht unterstützt'), findsWidgets);
    });
  });
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/purchases/data/receipt_image_policy.dart';

import 'receipt_image_policy_test.dart' show jpeg;

/// Synthetic, non-copyright receipts: small printed German grocery lines,
/// prices and a total, rendered at test time into REAL encoded PNG images (no
/// third-party receipt, no stored binary). They validate the client
/// preprocessing contract (type, size, orientation, bounding, resolution of
/// small print). Vision remains the only reader - no OCR is used as logic.
const _lines = [
  'MUSTER-MARKT GMBH',
  'Bio Hafermilch 1l          1,19 EUR',
  'Vollkornbrot 500g          2,49 EUR',
  'Tomaten 500g               1,79 EUR',
  'Hähnchenbrust 400g         4,99 EUR',
  'Basmati Reis 1kg           3,29 EUR',
  'SUMME                     13,75 EUR',
];

Future<Uint8List> _renderReceipt({
  required int width,
  required int height,
  required double fontSize,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  var y = fontSize;
  for (final line in _lines) {
    final painter = TextPainter(
      text: TextSpan(
        text: line,
        style: TextStyle(
          color: const ui.Color(0xFF000000),
          fontSize: fontSize,
          fontFamily: 'Courier',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width.toDouble());
    painter.paint(canvas, ui.Offset(fontSize, y));
    y += fontSize * 1.8;
  }
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<int> _darkPixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData();
  var dark = 0;
  for (var i = 0; i < data!.lengthInBytes; i += 4) {
    if (data.getUint8(i) < 100) dark++;
  }
  frame.image.dispose();
  codec.dispose();
  return dark;
}

void main() {
  testWidgets(
    'a real rendered receipt is recognised: type, size, text present, accepted',
    (tester) async {
      await tester.runAsync(() async {
        final png = await _renderReceipt(
          width: 900,
          height: 1400,
          fontSize: 28,
        );

        final info = inspectReceiptImage(png);

        expect(info.mimeType, 'image/png');
        expect((info.width, info.height), (900, 1400));
        expect(info.ok, isTrue);
        expect(
          await _darkPixels(png),
          greaterThan(2000),
          reason: 'the fixture really contains printed lines',
        );
      });
    },
  );

  testWidgets(
    'a large-resolution capture is bounded, and small print stays legible after bounding',
    (tester) async {
      await tester.runAsync(() async {
        // A 12 MP phone frame of a receipt: 3024 x 4032.
        final png = await _renderReceipt(
          width: 3024,
          height: 4032,
          fontSize: 56,
        );
        final info = inspectReceiptImage(png);
        expect((info.width, info.height), (3024, 4032));

        final bounded = boundedSize(info.width!, info.height!);

        expect(bounded.height, kReceiptMaxEdgePx);
        expect(bounded.width, lessThan(kReceiptMaxEdgePx));
        final scale = bounded.height / info.height!;
        expect(
          scale,
          greaterThan(0.55),
          reason: 'never shrunk beyond what the vision model needs',
        );
        // 56 px print in the original; still >= 30 px (about 5 px x-height at
        // the model\'s own 2048 px working size) after our bounding.
        expect(56 * scale, greaterThanOrEqualTo(30));
        // The encoded upload stays far below the client ceiling.
        expect(png.length, lessThan(kReceiptMaxUploadBytes));
      });
    },
  );

  test('boundedSize never upscales and keeps the aspect ratio', () {
    expect(boundedSize(1200, 1800), (width: 1200, height: 1800));
    final b = boundedSize(4000, 6000);
    expect(b.height, kReceiptMaxEdgePx);
    expect((b.width / b.height - 4000 / 6000).abs(), lessThan(0.002));
  });

  group('rotated captures (EXIF orientation)', () {
    test('a sideways phone photo (orientation 6) is read as portrait', () {
      final info = inspectReceiptImage(
        jpeg(width: 4032, height: 3024, orientation: 6),
      );
      expect(info.orientation, 6);
      expect(info.displayedSize, (width: 3024, height: 4032));
      expect(info.ok, isTrue);
    });

    test(
      'upside-down (3) keeps its size; all four mirrored/rotated cases parse',
      () {
        expect(
          inspectReceiptImage(
            jpeg(width: 3000, height: 4000, orientation: 3),
          ).displayedSize,
          (width: 3000, height: 4000),
        );
        for (final o in [5, 6, 7, 8]) {
          expect(
            inspectReceiptImage(
              jpeg(width: 4000, height: 3000, orientation: o),
            ).displayedSize,
            (width: 3000, height: 4000),
            reason: 'orientation $o swaps the displayed axes',
          );
        }
      },
    );

    test(
      'the small-photo rule uses the DISPLAYED short edge, not the raw one',
      () {
        // Raw 3000x400 rotated 90 degrees is a 400x3000 portrait: still too small.
        final info = inspectReceiptImage(
          jpeg(width: 3000, height: 400, orientation: 6),
        );
        expect(info.issue, ReceiptImageIssue.tooSmall);
      },
    );
  });

  testWidgets(
    'an unreadably small rendered receipt is explained, not uploaded',
    (tester) async {
      await tester.runAsync(() async {
        final png = await _renderReceipt(width: 300, height: 420, fontSize: 9);
        final info = inspectReceiptImage(png);
        expect(info.issue, ReceiptImageIssue.tooSmall);
        expect(receiptIssueMessage(info.issue!), contains('zu klein'));
      });
    },
  );

  test(
    'MIME is taken from the bytes: a PNG named .jpg stays image/png',
    () async {
      final info = inspectReceiptImage(
        Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
          0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, //
          0, 0, 4, 0, 0, 0, 6, 0, 8, 6, 0, 0, 0,
        ]),
      );
      expect(info.mimeType, 'image/png');
      expect((info.width, info.height), (1024, 1536));
    },
  );
}

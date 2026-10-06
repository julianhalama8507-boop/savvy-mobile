import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';
import 'package:savvy/features/purchases/data/receipt_image_policy.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';

/// Builds the minimum JPEG header the inspector reads: SOI, an optional EXIF
/// orientation, and a SOF0 frame header with the given pixel size.
Uint8List jpeg({
  required int width,
  required int height,
  int? orientation,
  int padTo = 0,
}) {
  final b = BytesBuilder();
  b.add([0xFF, 0xD8]);
  if (orientation != null) {
    final tiff = <int>[
      0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, // II, 42, IFD at 8
      0x01, 0x00, // one entry
      0x12,
      0x01,
      0x03,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      orientation,
      0x00,
      0x00,
      0x00,
      0x00, 0x00, 0x00, 0x00, // next IFD
    ];
    final payload = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00, ...tiff];
    final length = payload.length + 2;
    b.add([0xFF, 0xE1, length >> 8, length & 0xFF, ...payload]);
  }
  b.add([
    0xFF,
    0xC0,
    0x00,
    0x11,
    0x08,
    height >> 8,
    height & 0xFF,
    width >> 8,
    width & 0xFF,
    0x03,
    0x01,
    0x22,
    0x00,
    0x02,
    0x11,
    0x01,
    0x03,
    0x11,
    0x01,
  ]);
  b.add([0xFF, 0xD9]);
  final out = b.toBytes();
  if (padTo > out.length) {
    return Uint8List.fromList([
      ...out,
      ...List<int>.filled(padTo - out.length, 0),
    ]);
  }
  return out;
}

Uint8List png({required int width, required int height}) {
  final data = ByteData(33);
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < 8; i++) {
    data.setUint8(i, signature[i]);
  }
  data.setUint32(8, 13);
  for (final (i, c) in 'IHDR'.codeUnits.indexed) {
    data.setUint8(12 + i, c);
  }
  data.setUint32(16, width);
  data.setUint32(20, height);
  return data.buffer.asUint8List();
}

Uint8List webp({required int width, required int height}) {
  final b = ByteData(30);
  for (final (i, c) in 'RIFF'.codeUnits.indexed) {
    b.setUint8(i, c);
  }
  for (final (i, c) in 'WEBP'.codeUnits.indexed) {
    b.setUint8(8 + i, c);
  }
  for (final (i, c) in 'VP8 '.codeUnits.indexed) {
    b.setUint8(12 + i, c);
  }
  b.setUint16(26, width, Endian.little);
  b.setUint16(28, height, Endian.little);
  return b.buffer.asUint8List();
}

class _CapturingPicker implements ImagePicker {
  double? maxWidth, maxHeight;
  int? imageQuality;
  bool? requestFullMetadata;
  ImageSource? source;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    this.source = source;
    this.maxWidth = maxWidth;
    this.maxHeight = maxHeight;
    this.imageQuality = imageQuality;
    this.requestFullMetadata = requestFullMetadata;
    return XFile.fromData(
      jpeg(width: 1800, height: 2400),
      name: 'bon.jpg',
      mimeType: 'image/png',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GatedRepository implements PurchasesRepository {
  final gate = Completer<void>();
  int extractCalls = 0;

  @override
  Future<ReceiptDraftResult> extractReceiptDraft(
    String workspaceId, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    extractCalls++;
    await gate.future;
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

void main() {
  group('inspectReceiptImage (pure)', () {
    test('reads the real type from the bytes, never from a file name', () {
      expect(
        inspectReceiptImage(jpeg(width: 1800, height: 2400)).mimeType,
        'image/jpeg',
      );
      expect(
        inspectReceiptImage(png(width: 1800, height: 2400)).mimeType,
        'image/png',
      );
      expect(
        inspectReceiptImage(webp(width: 1800, height: 2400)).mimeType,
        'image/webp',
      );
    });

    test('reads pixel dimensions of every supported format', () {
      for (final bytes in [
        jpeg(width: 2400, height: 1800),
        png(width: 2400, height: 1800),
        webp(width: 2400, height: 1800),
      ]) {
        final info = inspectReceiptImage(bytes);
        expect((info.width, info.height), (2400, 1800));
        expect(info.ok, isTrue);
      }
    });

    test('unsupported types are rejected (GIF, PDF, text, random bytes)', () {
      for (final bytes in [
        Uint8List.fromList('GIF89a'.codeUnits + List.filled(64, 0)),
        Uint8List.fromList('%PDF-1.7'.codeUnits + List.filled(64, 0)),
        Uint8List.fromList('not an image at all'.codeUnits),
      ]) {
        expect(
          inspectReceiptImage(bytes).issue,
          ReceiptImageIssue.unsupportedType,
        );
      }
      expect(inspectReceiptImage(Uint8List(0)).issue, ReceiptImageIssue.empty);
    });

    test('a photo over the upload ceiling is flagged, one under it is not', () {
      final over = jpeg(
        width: 2400,
        height: 1800,
        padTo: kReceiptMaxUploadBytes + 1,
      );
      final under = jpeg(
        width: 2400,
        height: 1800,
        padTo: kReceiptMaxUploadBytes,
      );
      expect(inspectReceiptImage(over).issue, ReceiptImageIssue.tooLarge);
      expect(inspectReceiptImage(under).issue, isNull);
      expect(
        kReceiptMaxUploadBytes,
        lessThan(8 * 1024 * 1024),
        reason: 'below the backend limit',
      );
    });

    test(
      'an unreadably small photo is rejected before it burns an AI request',
      () {
        final tiny = inspectReceiptImage(jpeg(width: 320, height: 400));
        expect(tiny.issue, ReceiptImageIssue.tooSmall);
        expect(
          receiptIssueMessage(ReceiptImageIssue.tooSmall),
          contains('zu klein'),
        );
      },
    );
  });

  group('orientation and bounding', () {
    test(
      'an EXIF-rotated camera photo reports its DISPLAYED (upright) size',
      () {
        final raw = inspectReceiptImage(
          jpeg(width: 4000, height: 3000, orientation: 6),
        );
        expect(raw.orientation, 6);
        expect(raw.displayedSize, (width: 3000, height: 4000));
        expect(
          inspectReceiptImage(
            jpeg(width: 4000, height: 3000, orientation: 1),
          ).displayedSize,
          (width: 4000, height: 3000),
        );
        expect(
          inspectReceiptImage(jpeg(width: 4000, height: 3000)).orientation,
          isNull,
        );
      },
    );

    test(
      'an oversized photo is bounded to the long edge, aspect ratio kept, never upscaled',
      () {
        expect(boundedSize(4032, 3024), (width: 2400, height: 1800));
        expect(boundedSize(3024, 4032), (width: 1800, height: 2400));
        expect(boundedSize(1200, 1600), (
          width: 1200,
          height: 1600,
        ), reason: 'small stays as is');
        expect(boundedSize(9000, 1500).width, 2400);
      },
    );

    test(
      'a bounded valid receipt photo stays readable (small print keeps its pixels)',
      () {
        final bounded = boundedSize(4032, 3024);
        final shortEdge =
            bounded.width < bounded.height ? bounded.width : bounded.height;
        expect(shortEdge, greaterThanOrEqualTo(kReceiptMinShortEdgePx));
        final info = inspectReceiptImage(
          jpeg(width: bounded.width, height: bounded.height),
        );
        expect(info.ok, isTrue);
        expect(
          kReceiptJpegQuality,
          greaterThanOrEqualTo(90),
          reason: 'no destructive compression',
        );
      },
    );
  });

  group('picker', () {
    test(
      'asks the platform to bound, re-encode upright and strip metadata',
      () async {
        final fake = _CapturingPicker();
        final picked = await PluginReceiptImagePicker(
          fake,
        ).pick(ImageSource.camera);

        expect(fake.maxWidth, kReceiptMaxEdgePx.toDouble());
        expect(fake.maxHeight, kReceiptMaxEdgePx.toDouble());
        expect(fake.imageQuality, kReceiptJpegQuality);
        expect(fake.requestFullMetadata, isFalse);
        expect(fake.source, ImageSource.camera);
        expect(
          picked!.mimeType,
          'image/jpeg',
          reason: 'the real type wins over the declared one',
        );
        expect(
          picked.filename,
          'receipt.jpg',
          reason: 'XFile.fromData has no name: the safe default is used',
        );
      },
    );
  });

  group('duplicate submission', () {
    test(
      'a second extraction while one is running never makes a second provider call',
      () async {
        final repo = _GatedRepository();
        final container = ProviderContainer(
          overrides: [
            purchasesRepositoryProvider.overrideWithValue(repo),
            activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          ],
        );
        addTearDown(container.dispose);
        container.listen(purchaseDraftControllerProvider, (_, _) {});
        final notifier = container.read(
          purchaseDraftControllerProvider.notifier,
        );

        final first = notifier.startReceiptExtraction(
          bytes: [1, 2, 3],
          filename: 'a.jpg',
          contentType: 'image/jpeg',
        );
        await Future<void>.delayed(Duration.zero);
        final second = notifier.startReceiptExtraction(
          bytes: [1, 2, 3],
          filename: 'a.jpg',
          contentType: 'image/jpeg',
        );
        repo.gate.complete();
        await Future.wait([first, second]);

        expect(repo.extractCalls, 1);
      },
    );
  });
}

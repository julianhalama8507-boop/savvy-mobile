import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// Longest edge (px) a receipt photo is bounded to BEFORE upload. Phone
/// cameras produce 4000-px-plus frames; the vision model reads a receipt
/// downscaled to about 2048 px anyway, so more pixels only cost upload time.
/// 2400 keeps small printed text crisp while bounding the payload.
const int kReceiptMaxEdgePx = 2400;

/// JPEG quality of the re-encoded photo. 90 keeps thin receipt print legible
/// (the previous 85 over-compressed fine glyphs) at a still modest size.
const int kReceiptJpegQuality = 90;

/// Client-side ceiling, safely below the backend's 8 MiB hard limit so an
/// oversize photo is explained on the phone instead of failing after a long
/// upload.
const int kReceiptMaxUploadBytes = 7 * 1024 * 1024;

/// Below this short edge the print is physically unreadable; the user is asked
/// for a closer photo instead of burning an AI request on noise.
const int kReceiptMinShortEdgePx = 480;

enum ReceiptImageIssue { empty, unsupportedType, tooLarge, tooSmall }

/// What the cheap, pure inspection of a photo's bytes found.
@immutable
class ReceiptImageInfo {
  const ReceiptImageInfo({
    required this.mimeType,
    required this.width,
    required this.height,
    required this.orientation,
    required this.byteLength,
    this.issue,
  });

  /// `image/jpeg` | `image/png` | `image/webp` | `null` when unrecognised.
  final String? mimeType;
  final int? width;
  final int? height;

  /// EXIF orientation 1..8 (1 = upright). `null` when the photo has none -
  /// which is what a plugin-re-encoded (already upright) photo looks like.
  final int? orientation;
  final int byteLength;
  final ReceiptImageIssue? issue;

  bool get ok => issue == null;

  /// Pixels as DISPLAYED, i.e. after applying an EXIF rotation of 90/270.
  ({int width, int height})? get displayedSize {
    final w = width, h = height;
    if (w == null || h == null) return null;
    final swapped =
        orientation != null && orientation! >= 5 && orientation! <= 8;
    return swapped ? (width: h, height: w) : (width: w, height: h);
  }
}

/// The size an image of [width] x [height] is scaled to so its longest edge is
/// at most [maxEdge], keeping the aspect ratio. Never upscales.
({int width, int height}) boundedSize(
  int width,
  int height, {
  int maxEdge = kReceiptMaxEdgePx,
}) {
  final longest = width > height ? width : height;
  if (longest <= maxEdge || longest <= 0) return (width: width, height: height);
  final scale = maxEdge / longest;
  return (
    width: (width * scale).round().clamp(1, maxEdge),
    height: (height * scale).round().clamp(1, maxEdge),
  );
}

String? _sniffMime(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A) {
    return 'image/png';
  }
  if (b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

int _be16(Uint8List b, int i) => (b[i] << 8) | b[i + 1];
int _be32(Uint8List b, int i) =>
    (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
int _le16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);
int _le24(Uint8List b, int i) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);

/// Dimensions + EXIF orientation of a JPEG, read from its markers only.
({int? width, int? height, int? orientation}) _jpegInfo(Uint8List b) {
  int? width, height, orientation;
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) {
      i++;
      continue;
    }
    final marker = b[i + 1];
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      i += 2;
      continue;
    }
    if (marker == 0xFF) {
      i++;
      continue;
    }
    final length = _be16(b, i + 2);
    if (length < 2) break;
    final segmentStart = i + 4;
    if (marker == 0xE1 && segmentStart + 14 <= b.length) {
      // "Exif\0\0" then a TIFF header.
      if (b[segmentStart] == 0x45 &&
          b[segmentStart + 1] == 0x78 &&
          b[segmentStart + 2] == 0x69 &&
          b[segmentStart + 3] == 0x66) {
        orientation = _exifOrientation(b, segmentStart + 6, i + 2 + length);
      }
    }
    final isSof =
        (marker >= 0xC0 && marker <= 0xCF) &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof && segmentStart + 5 <= b.length) {
      height = _be16(b, segmentStart + 1);
      width = _be16(b, segmentStart + 3);
      break;
    }
    i += 2 + length;
  }
  return (width: width, height: height, orientation: orientation);
}

int? _exifOrientation(Uint8List b, int tiff, int end) {
  if (tiff + 8 > b.length) return null;
  final little = b[tiff] == 0x49 && b[tiff + 1] == 0x49;
  final big = b[tiff] == 0x4D && b[tiff + 1] == 0x4D;
  if (!little && !big) return null;
  int u16(int o) => little ? _le16(b, o) : _be16(b, o);
  int u32(int o) =>
      little
          ? (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24))
          : _be32(b, o);
  final ifd = tiff + u32(tiff + 4);
  if (ifd + 2 > b.length || ifd + 2 > end) return null;
  final count = u16(ifd);
  for (var n = 0; n < count; n++) {
    final entry = ifd + 2 + n * 12;
    if (entry + 12 > b.length) return null;
    if (u16(entry) == 0x0112) {
      final value = u16(entry + 8);
      return value >= 1 && value <= 8 ? value : null;
    }
  }
  return null;
}

({int? width, int? height}) _pngInfo(Uint8List b) {
  if (b.length < 24) return (width: null, height: null);
  return (width: _be32(b, 16), height: _be32(b, 20));
}

({int? width, int? height}) _webpInfo(Uint8List b) {
  if (b.length < 30) return (width: null, height: null);
  final fourCc = String.fromCharCodes(b.sublist(12, 16));
  if (fourCc == 'VP8 ' && b.length >= 30) {
    return (width: _le16(b, 26) & 0x3FFF, height: _le16(b, 28) & 0x3FFF);
  }
  if (fourCc == 'VP8L' && b.length >= 25) {
    final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
    return (width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1);
  }
  if (fourCc == 'VP8X' && b.length >= 30) {
    return (width: _le24(b, 24) + 1, height: _le24(b, 27) + 1);
  }
  return (width: null, height: null);
}

/// Pure, dependency-free inspection of a receipt photo BEFORE it is uploaded:
/// real type (by magic bytes, never the file name), pixel size, EXIF
/// orientation and the problems that make an upload pointless.
ReceiptImageInfo inspectReceiptImage(Uint8List bytes) {
  if (bytes.isEmpty) {
    return const ReceiptImageInfo(
      mimeType: null,
      width: null,
      height: null,
      orientation: null,
      byteLength: 0,
      issue: ReceiptImageIssue.empty,
    );
  }
  final mime = _sniffMime(bytes);
  if (mime == null) {
    return ReceiptImageInfo(
      mimeType: null,
      width: null,
      height: null,
      orientation: null,
      byteLength: bytes.length,
      issue: ReceiptImageIssue.unsupportedType,
    );
  }
  int? width, height, orientation;
  switch (mime) {
    case 'image/jpeg':
      final info = _jpegInfo(bytes);
      (width, height, orientation) = (
        info.width,
        info.height,
        info.orientation,
      );
    case 'image/png':
      final info = _pngInfo(bytes);
      (width, height) = (info.width, info.height);
    default:
      final info = _webpInfo(bytes);
      (width, height) = (info.width, info.height);
  }

  ReceiptImageIssue? issue;
  if (bytes.length > kReceiptMaxUploadBytes) {
    issue = ReceiptImageIssue.tooLarge;
  } else if (width != null && height != null) {
    final shortEdge = width < height ? width : height;
    if (shortEdge < kReceiptMinShortEdgePx) issue = ReceiptImageIssue.tooSmall;
  }
  return ReceiptImageInfo(
    mimeType: mime,
    width: width,
    height: height,
    orientation: orientation,
    byteLength: bytes.length,
    issue: issue,
  );
}

/// German, user-facing explanation of an [ReceiptImageIssue].
String receiptIssueMessage(ReceiptImageIssue issue) => switch (issue) {
  ReceiptImageIssue.empty =>
    'Das Foto ist leer. Bitte versuche es noch einmal.',
  ReceiptImageIssue.unsupportedType =>
    'Dieses Bildformat wird nicht unterstützt. Bitte nutze ein JPEG-, PNG- oder WEBP-Foto.',
  ReceiptImageIssue.tooLarge =>
    'Das Foto ist zu groß. Bitte mache es noch einmal mit der Kamera.',
  ReceiptImageIssue.tooSmall =>
    'Das Foto ist zu klein oder zu unscharf zum Lesen. Bitte näher an den Beleg gehen.',
};

/// One photo as handed to the upload.
@immutable
class PickedReceiptImage {
  const PickedReceiptImage({
    required this.bytes,
    required this.filename,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
}

/// The seam in front of the camera / gallery plugin (a fake in tests).
abstract class ReceiptImagePicker {
  Future<PickedReceiptImage?> pick(ImageSource source);
}

/// Camera / gallery through `image_picker`, asking the platform to bound the
/// photo to [kReceiptMaxEdgePx] and re-encode it upright (EXIF orientation
/// applied, metadata dropped) at [kReceiptJpegQuality]. The plugin does the
/// pixel work natively - no image library is added for it.
class PluginReceiptImagePicker implements ReceiptImagePicker {
  PluginReceiptImagePicker([ImagePicker? picker])
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedReceiptImage?> pick(ImageSource source) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: kReceiptMaxEdgePx.toDouble(),
      maxHeight: kReceiptMaxEdgePx.toDouble(),
      imageQuality: kReceiptJpegQuality,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    // The declared type is never trusted: the real one comes from the bytes.
    final mime = _sniffMime(bytes) ?? file.mimeType ?? 'image/jpeg';
    final name = file.name.isEmpty ? 'receipt.jpg' : file.name;
    return PickedReceiptImage(bytes: bytes, filename: name, mimeType: mime);
  }
}

final receiptImagePickerProvider = Provider<ReceiptImagePicker>(
  (ref) => PluginReceiptImagePicker(),
);

/// Turns the raw string a scanner decoded (EAN/UPC barcode OR QR code) into the
/// product code the existing product-resolution path understands.
///
/// The backend's `GET /products/{ws}/lookup` only accepts a GTIN: 8-14 digits.
/// A barcode is already exactly that. A QR code can carry the same GTIN in
/// three honest ways, all recognised here without inventing anything:
///
/// * the plain digits,
/// * a GS1 element string `(01)04012345678901...`,
/// * a GS1 Digital Link URL `https://example.org/01/04012345678901/...`.
///
/// Everything else (a website, a Wi-Fi code, free text, a coupon) is NOT a
/// product: [parseProductCode] returns `null` and the caller must not look
/// anything up, must not create a product and must not mutate any state.
final RegExp _gtin = RegExp(r'^\d{8,14}$');
final RegExp _gs1ElementString = RegExp(r'^\(01\)(\d{14})(?:\(|$|\d)');
final RegExp _gs1DigitalLink = RegExp(
  r'^https?://[^\s/]+/(?:[^\s/?#]+/)*01/(\d{14})(?:[/?#]|$)',
  caseSensitive: false,
);

String? parseProductCode(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text.length > 512) return null;
  if (_gtin.hasMatch(text)) return text;
  final element = _gs1ElementString.firstMatch(text);
  if (element != null) return _stripLeadingZeros(element.group(1)!);
  final link = _gs1DigitalLink.firstMatch(text);
  if (link != null) return _stripLeadingZeros(link.group(1)!);
  return null;
}

/// A 14-digit GTIN that is really an EAN-13 / UPC-A padded with zeros is looked
/// up under its canonical short form, so it hits the same catalog / cache row a
/// plain barcode scan of that product does. Never shortened below 8 digits.
String _stripLeadingZeros(String gtin14) {
  var value = gtin14;
  while (value.length > 13 && value.startsWith('0')) {
    value = value.substring(1);
  }
  return value;
}

/// The user-facing explanation when a scan is not a product code.
const String kNotAProductCodeMessage =
    'Das ist kein Produktcode. Bitte einen Barcode oder den QR-Code '
    'einer Produktverpackung scannen.';

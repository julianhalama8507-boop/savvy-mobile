import 'dart:math';

/// Generates a random RFC-4122 v4 UUID string, e.g. for a client-side
/// idempotency key on a mutating request that performs a real multi-domain
/// effect (e.g. `ShoppingRepository.barcodePurchase`, the purchase capture flow).
///
/// No `uuid` package is added for this — a cryptographically random v4
/// UUID is a few lines with `dart:math`'s `Random.secure()`, and this is
/// the only call site today.
String generateIdempotencyKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx

  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

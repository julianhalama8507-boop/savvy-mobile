import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/state/session_controller.dart';
import '../../features/commands/models/command_models.dart';
import '../../features/integrations/models/integration_models.dart';

/// The mobile "level 1" fast cache for RESOLUTION / INTERPRETATION only.
///
/// What it may hold (small, bounded, in memory):
///  * a barcode / QR -> product metadata resolution,
///  * a normalized spoken/typed command -> its interpreted [CommandIntent].
///
/// What it must never hold: the result or the execution of a side-effectful
/// command (an "add 2 l oat milk" is always a fresh, authorised, idempotent
/// write - only its *meaning* may be reused), raw receipt photos, raw audio,
/// auth secrets. Canonical learned mappings live on the server, scoped to the
/// workspace; this cache is only a speed-up in front of them.
///
/// Scope: one cache instance belongs to ONE (user, workspace). The provider
/// below is rebuilt - and therefore emptied - whenever either changes, which
/// covers logout and workspace switches by construction.
class ResolutionCache {
  ResolutionCache({this.capacity = 128});

  /// Hard bound on the number of entries across all kinds (LRU eviction).
  final int capacity;

  final LinkedHashMap<String, Object> _entries = LinkedHashMap();

  /// Test-visible counters (never sent anywhere).
  int hits = 0;
  int misses = 0;

  int get length => _entries.length;

  T? _get<T extends Object>(String key) {
    final value = _entries.remove(key);
    if (value is! T) {
      misses++;
      return null;
    }
    _entries[key] = value; // most recently used
    hits++;
    return value;
  }

  void _put(String key, Object value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  // -- barcode / QR resolution ------------------------------------------------
  static String _barcodeKey(String code) => 'barcode:${code.trim()}';

  ProductLookupResult? barcode(String code) =>
      _get<ProductLookupResult>(_barcodeKey(code));

  void putBarcode(ProductLookupResult result) {
    // Only a positive resolution is worth reusing; "not found" may change.
    if (result.found) _put(_barcodeKey(result.barcode), result);
  }

  /// The user CONFIRMED a (possibly corrected) name for [code]: that mapping
  /// replaces whatever stale resolution was cached.
  void confirmBarcodeName(
    String code,
    String confirmedName, {
    ProductLookupResult? base,
  }) {
    final name = confirmedName.trim();
    if (name.isEmpty) {
      invalidateBarcode(code);
      return;
    }
    _put(
      _barcodeKey(code),
      ProductLookupResult(
        found: true,
        barcode: code.trim(),
        productName: name,
        brand: base?.brand,
        nutritionBasis: base?.nutritionBasis ?? NutritionBasis.unknown,
        kcal: base?.kcal,
        proteinG: base?.proteinG,
        carbsG: base?.carbsG,
        fatG: base?.fatG,
        servingSizeG: base?.servingSizeG,
        source: base?.source,
        packageQuantity: base?.packageQuantity,
        packageUnit: base?.packageUnit,
      ),
    );
  }

  void invalidateBarcode(String code) => _entries.remove(_barcodeKey(code));

  // -- command interpretation ----------------------------------------------------
  /// Lower-case, punctuation-free, single-spaced: "2x Hafermilch!" and
  /// "2x hafermilch" resolve to the same key.
  static String normalizeTranscript(String text) =>
      text
          .toLowerCase()
          .replaceAll(RegExp(r'[^\p{L}\p{N}\s,.]', unicode: true), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  static String _intentKey(CommandSurface? surface, String normalized) =>
      'intent:${surface?.wire ?? '-'}:$normalized';

  CommandIntent? intent(CommandSurface? surface, String transcript) =>
      _get<CommandIntent>(_intentKey(surface, normalizeTranscript(transcript)));

  /// Only the INTERPRETATION is stored - never an execution result.
  void putIntent(
    CommandSurface? surface,
    String transcript,
    CommandIntent intent,
  ) {
    if (intent.intentType == CommandIntentType.unsupported) return;
    _put(_intentKey(surface, normalizeTranscript(transcript)), intent);
  }

  void invalidateIntent(CommandSurface? surface, String transcript) =>
      _entries.remove(_intentKey(surface, normalizeTranscript(transcript)));

  /// Drops everything (an explicit correction that may change canonical
  /// mappings, sign-out, ...).
  void clear() {
    _entries.clear();
  }
}

/// One cache per (user, workspace): rebuilt - hence emptied - on logout and on
/// every workspace switch.
final resolutionCacheProvider = Provider<ResolutionCache>((ref) {
  // Watching the identity is the scoping mechanism; the value itself is unused.
  ref.watch(
    sessionControllerProvider.select((async) {
      final s = async.valueOrNull;
      return (s?.userId, s?.workspaceId);
    }),
  );
  return ResolutionCache();
});

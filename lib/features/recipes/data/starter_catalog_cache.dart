import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/recipe_models.dart';
import 'recipes_repository.dart';

/// A previously downloaded starter catalog together with the server revision
/// it was current at.
class CachedStarterCatalog {
  const CachedStarterCatalog({required this.revision, required this.entries});

  final String revision;

  /// Raw backend JSON, parsed on read so a model change can never be served
  /// from a stale, differently-shaped cache.
  final List<Map<String, dynamic>> entries;
}

abstract class StarterCatalogCache {
  Future<CachedStarterCatalog?> read();
  Future<void> write(CachedStarterCatalog catalog);
}

/// On-device cache. Corrupt or unreadable content is treated as "no cache"
/// and never throws: the catalog is always re-derivable from the backend.
class PreferencesStarterCatalogCache implements StarterCatalogCache {
  static const _key = 'starter_catalog_cache_v1';

  @override
  Future<CachedStarterCatalog?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final revision = decoded['revision'];
      final entries = decoded['entries'];
      if (revision is! String || entries is! List) return null;
      return CachedStarterCatalog(
        revision: revision,
        entries: [
          for (final e in entries)
            if (e is Map) Map<String, dynamic>.from(e),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(CachedStarterCatalog catalog) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({'revision': catalog.revision, 'entries': catalog.entries}),
      );
    } catch (_) {
      // A cache write failure only costs a re-download next time.
    }
  }
}

final starterCatalogCacheProvider = Provider<StarterCatalogCache>(
  (ref) => PreferencesStarterCatalogCache(),
);

/// Loads the starter catalog with a freshness check, so recipes the backend
/// imported after the app was installed appear without an app update:
///
/// 1. ask the backend for the cheap catalog revision;
/// 2. the cache is used only when its revision equals the server's;
/// 3. any other case (no cache, older revision) downloads and re-caches.
///
/// If the revision probe itself fails the full list is requested, and a
/// cached copy is used only when the network is unavailable - an outdated
/// catalog is never preferred over a reachable server.
class StarterCatalogLoader {
  const StarterCatalogLoader(this._repository, this._cache);

  final RecipesRepository _repository;
  final StarterCatalogCache _cache;

  Future<List<StarterRecipe>> load(String workspaceId) async {
    final cached = await _cache.read();
    String? serverRevision;
    try {
      serverRevision = await _repository.fetchStarterCatalogRevision(workspaceId);
    } catch (_) {
      serverRevision = null;
    }
    if (cached != null && serverRevision != null && cached.revision == serverRevision) {
      return _parse(cached.entries);
    }
    try {
      final entries = await _repository.fetchStarterCatalogJson(workspaceId);
      if (serverRevision != null) {
        await _cache.write(
          CachedStarterCatalog(revision: serverRevision, entries: entries),
        );
      }
      return _parse(entries);
    } catch (_) {
      if (cached != null && serverRevision == null) return _parse(cached.entries);
      rethrow;
    }
  }

  static List<StarterRecipe> _parse(List<Map<String, dynamic>> entries) =>
      [for (final e in entries) StarterRecipe.fromJson(e)];
}

final starterCatalogLoaderProvider = Provider<StarterCatalogLoader>(
  (ref) => StarterCatalogLoader(
    ref.watch(recipesRepositoryProvider),
    ref.watch(starterCatalogCacheProvider),
  ),
);

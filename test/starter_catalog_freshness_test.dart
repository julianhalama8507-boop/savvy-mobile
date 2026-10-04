import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/recipes/data/starter_catalog_cache.dart';

import 'support/fake_recipes.dart';

class _MemoryCache implements StarterCatalogCache {
  CachedStarterCatalog? stored;
  int writes = 0;

  @override
  Future<CachedStarterCatalog?> read() async => stored;

  @override
  Future<void> write(CachedStarterCatalog catalog) async {
    writes++;
    stored = catalog;
  }
}

Map<String, dynamic> _entry(String key, String name) => {
      'key': key,
      'name': name,
      'servings': 2,
      'dietary_tag': null,
      'default_kcal': 500,
      'default_protein_g': 20,
      'default_carbs_g': 60,
      'default_fat_g': 10,
      'ingredients': <dynamic>[],
    };

void main() {
  late FakeRecipesRepository repo;
  late _MemoryCache cache;
  late StarterCatalogLoader loader;

  setUp(() {
    repo = FakeRecipesRepository();
    cache = _MemoryCache();
    loader = StarterCatalogLoader(repo, cache);
  });

  test('first run downloads the catalog and caches it with its revision', () async {
    repo
      ..catalogRevision = 'rev-1'
      ..catalogJson = [_entry('a', 'Nudeln')];
    final list = await loader.load('ws-1');
    expect(list.map((e) => e.name), ['Nudeln']);
    expect(cache.stored?.revision, 'rev-1');
    expect(repo.catalogJsonRequests, 1);
  });

  test('an up-to-date cache is used without downloading the catalog again', () async {
    repo
      ..catalogRevision = 'rev-1'
      ..catalogJson = [_entry('a', 'Nudeln')];
    await loader.load('ws-1');
    repo.catalogJson = [_entry('a', 'SOLLTE NICHT GELADEN WERDEN')];

    final list = await loader.load('ws-1');
    expect(list.single.name, 'Nudeln');
    expect(repo.catalogJsonRequests, 1, reason: 'only the cheap revision probe ran');
    expect(repo.revisionRequests, 2);
  });

  test('a stale cache and a newer server catalog lead to a refresh', () async {
    cache.stored = CachedStarterCatalog(revision: 'rev-old', entries: [_entry('a', 'Alt')]);
    repo
      ..catalogRevision = 'rev-new'
      ..catalogJson = [_entry('a', 'Alt'), _entry('b', 'Neu importiert')];

    final list = await loader.load('ws-1');
    expect(list.map((e) => e.name), ['Alt', 'Neu importiert']);
    expect(cache.stored?.revision, 'rev-new');
    expect(cache.writes, 1);
  });

  test('if the revision probe fails the reachable server still wins', () async {
    cache.stored = CachedStarterCatalog(revision: 'rev-old', entries: [_entry('a', 'Alt')]);
    repo
      ..failRevisionWith = Exception('probe down')
      ..catalogJson = [_entry('b', 'Frisch')];

    final list = await loader.load('ws-1');
    expect(list.single.name, 'Frisch');
    expect(cache.stored?.revision, 'rev-old', reason: 'unknown revision is never cached as current');
  });

  test('offline (probe and download fail) falls back to the cached copy', () async {
    cache.stored = CachedStarterCatalog(revision: 'rev-old', entries: [_entry('a', 'Alt')]);
    repo
      ..failRevisionWith = Exception('offline')
      ..failCatalogJsonWith = Exception('offline');

    final list = await loader.load('ws-1');
    expect(list.single.name, 'Alt');
  });

  test('a download failure with a reachable probe is an error, not stale data', () async {
    cache.stored = CachedStarterCatalog(revision: 'rev-old', entries: [_entry('a', 'Alt')]);
    repo
      ..catalogRevision = 'rev-new'
      ..failCatalogJsonWith = Exception('server error');

    expect(() => loader.load('ws-1'), throwsException);
  });

  test('no cache and no network is an error', () async {
    repo
      ..failRevisionWith = Exception('offline')
      ..failCatalogJsonWith = Exception('offline');
    expect(() => loader.load('ws-1'), throwsException);
  });
}

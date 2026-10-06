import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/cache/resolution_cache.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/integrations/models/integration_models.dart';

ProductLookupResult product(
  String code, {
  String name = 'Hafermilch',
  bool found = true,
}) => ProductLookupResult(
  found: found,
  barcode: code,
  productName: found ? name : null,
  brand: 'Oatly',
  nutritionBasis: NutritionBasis.per100g,
  kcal: 45,
  proteinG: 1,
  carbsG: 6.5,
  fatG: 1.5,
  source: 'off',
  packageQuantity: 1,
  packageUnit: 'l',
);

CommandIntent intent(String item) => CommandIntent(
  intentType: CommandIntentType.addShoppingItem,
  confidence: CommandConfidence.high,
  itemName: item,
  amount: 2,
  unit: 'l',
);

SessionData session(String ws, {int userId = 1}) => SessionData(
  userId: userId,
  email: 'u@example.com',
  displayName: 'U',
  workspaceId: ws,
  workspaces: [
    WorkspaceSummary(
      id: ws,
      name: ws,
      mode: 'single',
      memberId: 'm',
      isOwnerRole: true,
    ),
  ],
  accessToken: 'a',
  refreshToken: 'r',
);

class _Session extends SessionController {
  @override
  Future<SessionData?> build() async => session('ws-1');

  void switchTo(String ws) => state = AsyncData(session(ws));
  void signOut() => state = const AsyncData<SessionData?>(null);
}

void main() {
  group('barcode / QR resolution', () {
    test('a cache hit returns the SAME canonical resolution', () {
      final cache = ResolutionCache();
      final resolved = product('4001234567890');
      cache.putBarcode(resolved);

      final hit = cache.barcode('4001234567890');

      expect(identical(hit, resolved), isTrue);
      expect(hit!.productName, 'Hafermilch');
      expect(cache.hits, 1);
    });

    test('whitespace around a code does not create a second entry', () {
      final cache = ResolutionCache();
      cache.putBarcode(product('4001234567890'));
      expect(cache.barcode(' 4001234567890 '), isNotNull);
      expect(cache.length, 1);
    });

    test('"not found" is never cached (the catalog may learn it later)', () {
      final cache = ResolutionCache();
      cache.putBarcode(product('000', found: false));
      expect(cache.barcode('000'), isNull);
      expect(cache.length, 0);
    });

    test(
      'a confirmed correction replaces the stale mapping and keeps the facts',
      () {
        final cache = ResolutionCache();
        final stale = product('4001234567890', name: 'Falscher Name');
        cache.putBarcode(stale);

        cache.confirmBarcodeName(
          '4001234567890',
          '  Hafermilch Barista ',
          base: stale,
        );

        final now = cache.barcode('4001234567890')!;
        expect(now.productName, 'Hafermilch Barista');
        expect(now.found, isTrue);
        expect((now.kcal, now.packageQuantity, now.packageUnit), (45, 1, 'l'));
        expect(now.brand, 'Oatly');
      },
    );

    test(
      'an empty confirmed name invalidates instead of caching nothing-useful',
      () {
        final cache = ResolutionCache();
        cache.putBarcode(product('1'));
        cache.confirmBarcodeName('1', '   ');
        expect(cache.barcode('1'), isNull);
      },
    );
  });

  group('command interpretation', () {
    test('only the MEANING is cached; punctuation and case do not matter', () {
      final cache = ResolutionCache();
      cache.putIntent(
        CommandSurface.shopping,
        '2x Hafermilch!',
        intent('Hafermilch'),
      );

      final hit = cache.intent(CommandSurface.shopping, ' 2X   hafermilch ');

      expect(hit?.itemName, 'Hafermilch');
      // The cache API has no way to store or return an execution result.
      expect(hit, isA<CommandIntent>());
    });

    test('an interpretation is scoped to the surface it was made on', () {
      final cache = ResolutionCache();
      cache.putIntent(CommandSurface.shopping, 'milch', intent('Milch'));
      expect(cache.intent(CommandSurface.dashboard, 'milch'), isNull);
    });

    test('an unsupported interpretation is never cached', () {
      final cache = ResolutionCache();
      cache.putIntent(
        CommandSurface.shopping,
        'wetter',
        const CommandIntent(
          intentType: CommandIntentType.unsupported,
          confidence: CommandConfidence.high,
        ),
      );
      expect(cache.length, 0);
    });

    test('an invalidated interpretation is gone', () {
      final cache = ResolutionCache();
      cache.putIntent(CommandSurface.shopping, 'milch', intent('Milch'));
      cache.invalidateIntent(CommandSurface.shopping, 'Milch'.toLowerCase());
      expect(cache.intent(CommandSurface.shopping, 'milch'), isNull);
    });
  });

  group('bounds', () {
    test(
      'the cache is bounded; the least recently used entry is evicted first',
      () {
        final cache = ResolutionCache(capacity: 3);
        for (final code in ['1', '2', '3']) {
          cache.putBarcode(product(code));
        }
        cache.barcode('1'); // 1 is now the most recently used
        cache.putBarcode(product('4'));

        expect(cache.length, 3);
        expect(
          cache.barcode('2'),
          isNull,
          reason: 'the oldest unused entry was evicted',
        );
        expect(cache.barcode('1'), isNotNull);
        expect(cache.barcode('4'), isNotNull);
      },
    );

    test('clear empties everything', () {
      final cache = ResolutionCache()..putBarcode(product('1'));
      cache.putIntent(CommandSurface.shopping, 'a', intent('A'));
      cache.clear();
      expect(cache.length, 0);
    });
  });

  group('scoping by user and workspace', () {
    test(
      'a workspace switch and a logout each hand out a fresh, empty cache',
      () async {
        final container = ProviderContainer(
          overrides: [sessionControllerProvider.overrideWith(_Session.new)],
        );
        addTearDown(container.dispose);
        await container.read(sessionControllerProvider.future);
        container.listen(resolutionCacheProvider, (_, _) {});

        final first = container.read(resolutionCacheProvider);
        first.putBarcode(product('1'));
        expect(first.length, 1);

        (container.read(sessionControllerProvider.notifier) as _Session)
            .switchTo('ws-2');
        await Future<void>.delayed(Duration.zero);
        final second = container.read(resolutionCacheProvider);
        expect(identical(first, second), isFalse);
        expect(
          second.barcode('1'),
          isNull,
          reason: 'workspace 2 cannot see workspace 1 resolutions',
        );

        second.putBarcode(product('2'));
        (container.read(sessionControllerProvider.notifier) as _Session)
            .signOut();
        await Future<void>.delayed(Duration.zero);
        expect(container.read(resolutionCacheProvider).length, 0);
      },
    );

    test(
      'the same workspace keeps its cache across unrelated rebuilds',
      () async {
        final container = ProviderContainer(
          overrides: [sessionControllerProvider.overrideWith(_Session.new)],
        );
        addTearDown(container.dispose);
        await container.read(sessionControllerProvider.future);
        container.listen(resolutionCacheProvider, (_, _) {});

        final cache = container.read(resolutionCacheProvider)
          ..putBarcode(product('1'));
        expect(
          identical(cache, container.read(resolutionCacheProvider)),
          isTrue,
        );
        expect(container.read(resolutionCacheProvider).barcode('1'), isNotNull);
      },
    );
  });
}

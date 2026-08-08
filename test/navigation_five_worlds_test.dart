import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/core/design/world_palette.dart';

/// SPEC-011B Phase 1 — Nutrition promoted from a Dashboard hero section to
/// a real, fifth pager world at index 1. These tests assert the ordering
/// contract every index-dependent call site (`RootShell`, `WorldShell`,
/// `WorldTransitionNotifier`) relies on, without needing to pump a widget
/// tree or talk to the backend.
void main() {
  group('SavvyTab — five-world order', () {
    test('has exactly five tabs in the documented order', () {
      expect(SavvyTab.values, [
        SavvyTab.today,
        SavvyTab.nutrition,
        SavvyTab.kitchen,
        SavvyTab.shopping,
        SavvyTab.finance,
      ]);
    });

    test('Nutrition sits at index 1, between Dashboard and Kitchen', () {
      expect(SavvyTab.today.index, 0);
      expect(SavvyTab.nutrition.index, 1);
      expect(SavvyTab.kitchen.index, 2);
      expect(SavvyTab.shopping.index, 3);
      expect(SavvyTab.finance.index, 4);
    });
  });

  group('SavvyWorld.pager — matches SavvyTab order 1:1', () {
    test('has five worlds in the same order as SavvyTab', () {
      expect(SavvyWorld.pager, [
        SavvyWorld.dashboard,
        SavvyWorld.nutrition,
        SavvyWorld.kitchen,
        SavvyWorld.shopping,
        SavvyWorld.finance,
      ]);
    });

    test('forTab maps every tab to the world at the same pager index', () {
      for (final tab in SavvyTab.values) {
        expect(SavvyWorld.forTab(tab), SavvyWorld.pager[tab.index],
            reason: '$tab must map to the world the pager renders at the '
                'same index, or the swipe accent/background desyncs from '
                'the visible page');
      }
    });

    test('every existing world is still reachable at its own index', () {
      expect(SavvyWorld.pager[0], SavvyWorld.dashboard);
      expect(SavvyWorld.pager[2], SavvyWorld.kitchen);
      expect(SavvyWorld.pager[3], SavvyWorld.shopping);
      expect(SavvyWorld.pager[4], SavvyWorld.finance);
    });
  });

  group('selectForTileKey — tile routing', () {
    ProviderContainer container() {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      return c;
    }

    test("'calories' now routes Dashboard -> Nutrition", () {
      final c = container();
      c.read(selectedTabProvider.notifier).selectForTileKey('calories');
      expect(c.read(selectedTabProvider), SavvyTab.nutrition);
    });

    test('other tile keys are unchanged by the promotion', () {
      final cases = {
        'expiry': SavvyTab.kitchen,
        'shopping': SavvyTab.shopping,
        'budget': SavvyTab.finance,
        'unknown-key': SavvyTab.today,
      };
      for (final entry in cases.entries) {
        final c = container();
        c.read(selectedTabProvider.notifier).selectForTileKey(entry.key);
        expect(c.read(selectedTabProvider), entry.value, reason: entry.key);
      }
    });
  });

  group('WorldTransitionNotifier — five-page bounds', () {
    test('clamps the fractional page offset to [0, 4]', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(worldTransitionProvider.notifier);

      notifier.setOffset(-1.0);
      expect(container.read(worldTransitionProvider), 0.0);

      notifier.setOffset(10.0);
      expect(container.read(worldTransitionProvider), 4.0,
          reason: 'max offset must track SavvyTab.values.length - 1 (now 4, '
              'was 3 before the Nutrition promotion)');

      notifier.setOffset(2.4);
      expect(container.read(worldTransitionProvider), 2.4);
    });
  });

  group('Dashboard -> Nutrition -> Kitchen reachability', () {
    test('Dashboard can select directly into Nutrition', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(selectedTabProvider.notifier);

      expect(container.read(selectedTabProvider), SavvyTab.today);
      notifier.select(SavvyTab.nutrition);
      expect(container.read(selectedTabProvider), SavvyTab.nutrition);
    });

    test('Nutrition can select onward into Kitchen', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(selectedTabProvider.notifier);

      notifier.select(SavvyTab.nutrition);
      notifier.select(SavvyTab.kitchen);
      expect(container.read(selectedTabProvider), SavvyTab.kitchen);
    });
  });
}

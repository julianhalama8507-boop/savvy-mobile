import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/app/world_shell.dart';
import 'package:savvy/core/design/world_palette.dart';
import 'package:savvy/core/theme/app_colors.dart';

/// POLAWARE Phase 5 — the root shell has exactly three worlds. Nutrition and
/// Kitchen are nested screens of the Dashboard, not pager pages.
void main() {
  group('SavvyTab — three-world order', () {
    test('has exactly three tabs in the documented order', () {
      expect(SavvyTab.values, [
        SavvyTab.dashboard,
        SavvyTab.shopping,
        SavvyTab.finance,
      ]);
    });

    test('defaults to the Dashboard', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(selectedTabProvider), SavvyTab.dashboard);
    });
  });

  group('SavvyWorld.pager', () {
    test('matches SavvyTab order 1:1', () {
      expect(SavvyWorld.pager, [
        SavvyWorld.dashboard,
        SavvyWorld.shopping,
        SavvyWorld.finance,
      ]);
      for (final tab in SavvyTab.values) {
        expect(SavvyWorld.forTab(tab), SavvyWorld.pager[tab.index]);
      }
    });

    test('root world colours are green / yellow / red', () {
      expect(SavvyWorld.dashboard.accent, AppColors.green);
      expect(SavvyWorld.shopping.accent, AppColors.yellow);
      expect(SavvyWorld.finance.accent, AppColors.red);
    });

    test('nested worlds keep their own identity and are not pager pages', () {
      expect(SavvyWorld.pager, isNot(contains(SavvyWorld.nutrition)));
      expect(SavvyWorld.pager, isNot(contains(SavvyWorld.kitchen)));
      expect(SavvyWorld.nutrition.accent, isNot(SavvyWorld.dashboard.accent));
      expect(SavvyWorld.kitchen.accent, AppColors.blue);
    });

    test('brand purple is not a root world accent', () {
      for (final w in SavvyWorld.pager) {
        expect(w.accent, isNot(AppColors.purple));
      }
    });
  });

  group('selectForTileKey', () {
    test('routes only to root worlds', () {
      final cases = {
        'calories': SavvyTab.dashboard,
        'expiry': SavvyTab.dashboard,
        'shopping': SavvyTab.shopping,
        'budget': SavvyTab.finance,
        'unknown-key': SavvyTab.dashboard,
      };
      for (final entry in cases.entries) {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        c.read(selectedTabProvider.notifier).selectForTileKey(entry.key);
        expect(c.read(selectedTabProvider), entry.value, reason: entry.key);
      }
    });
  });

  group('WorldTransitionNotifier — three-page bounds', () {
    test('clamps the fractional page offset to [0, 2]', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final notifier = c.read(worldTransitionProvider.notifier);

      notifier.setOffset(-1.0);
      expect(c.read(worldTransitionProvider), 0.0);
      notifier.setOffset(10.0);
      expect(c.read(worldTransitionProvider), 2.0);
      notifier.setOffset(1.4);
      expect(c.read(worldTransitionProvider), 1.4);
    });
  });

  group('SavvyWorldPalette', () {
    test('interpolates between root worlds only', () {
      expect(SavvyWorldPalette.accentForPage(0), AppColors.green);
      expect(SavvyWorldPalette.accentForPage(1), AppColors.yellow);
      expect(SavvyWorldPalette.accentForPage(2), AppColors.red);
      expect(SavvyWorldPalette.accentForPage(9), AppColors.red);
    });
  });

  group('WorldShell', () {
    Widget host({Widget? dock, MediaQueryData? media}) {
      final controller = PageController();
      Widget child = MaterialApp(
        home: WorldShell(
          controller: controller,
          currentIndex: 0,
          onPageChanged: (_) {},
          onSelect: (_) {},
          bottomDock: dock,
          destinations: const [
            WorldDestination(
              icon: Icons.today_outlined,
              selectedIcon: Icons.today_rounded,
              label: 'Heute',
            ),
            WorldDestination(
              icon: Icons.shopping_cart_outlined,
              selectedIcon: Icons.shopping_cart_rounded,
              label: 'Einkauf',
            ),
            WorldDestination(
              icon: Icons.account_balance_wallet_outlined,
              selectedIcon: Icons.account_balance_wallet_rounded,
              label: 'Finanzen',
            ),
          ],
          pages: const [Text('p0'), Text('p1'), Text('p2')],
        ),
      );
      if (media != null) child = MediaQuery(data: media, child: child);
      return child;
    }

    testWidgets('shows three destinations and the dock above the nav bar', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(dock: const SizedBox(key: Key('dock'), height: 48)),
      );
      expect(find.text('Heute'), findsOneWidget);
      expect(find.text('Einkauf'), findsOneWidget);
      expect(find.text('Finanzen'), findsOneWidget);
      expect(find.text('Ernährung'), findsNothing);
      expect(find.text('Küche'), findsNothing);
      final dockY = tester.getTopLeft(find.byKey(const Key('dock'))).dy;
      final navY = tester.getTopLeft(find.text('Heute')).dy;
      expect(dockY, lessThan(navY));
    });

    testWidgets('lays out at 320x568 with large text without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          dock: const SizedBox(height: 48),
          media: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(2),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('animateToWorld jumps when motion is reduced', (tester) async {
      final controller = PageController();
      await tester.pumpWidget(
        MaterialApp(
          home: PageView(
            controller: controller,
            children: const [Text('a'), Text('b')],
          ),
        ),
      );
      animateToWorld(controller, 1, reduceMotion: true);
      await tester.pump();
      expect(controller.page, 1.0);
    });
  });
}

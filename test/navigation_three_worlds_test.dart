import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/app/world_card_pager.dart';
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

  group('WorldCardPager', () {
    Widget host({MediaQueryData? media}) {
      final controller = PageController();
      Widget child = MaterialApp(
        home: Scaffold(
          body: WorldCardPager(
            controller: controller,
            selectedIndex: 0,
            onSelected: (_) {},
            pages: const [Text('p0'), Text('p1'), Text('p2')],
          ),
        ),
      );
      if (media != null) child = MediaQuery(data: media, child: child);
      return child;
    }

    testWidgets('holds three card bodies and no navigation labels', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      expect(find.text('p0'), findsOneWidget);
      for (final label in ['Heute', 'Finanzen', 'Ernährung', 'Küche']) {
        expect(find.text(label), findsNothing, reason: label);
      }
    });

    testWidgets('lays out at 320x568 with large text without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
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

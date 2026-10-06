import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/world_card_pager.dart';
import 'package:savvy/core/design/world_motion.dart';
import 'package:savvy/core/design/world_palette.dart';
import 'package:savvy/core/theme/app_colors.dart';

void main() {
  group('world transition (pure)', () {
    test('accent follows page 0 / 1 / 2 and interpolates at midpoints', () {
      expect(SavvyWorldPalette.accentForPage(0), AppColors.green);
      expect(SavvyWorldPalette.accentForPage(1), AppColors.yellow);
      expect(SavvyWorldPalette.accentForPage(2), AppColors.red);
      expect(
        SavvyWorldPalette.accentForPage(0.5),
        Color.lerp(AppColors.green, AppColors.yellow, 0.5),
      );
      expect(
        SavvyWorldPalette.accentForPage(1.5),
        Color.lerp(AppColors.yellow, AppColors.red, 0.5),
      );
      expect(SavvyWorld.pager, hasLength(3));
    });

    test('there is no hard cut: accent changes continuously', () {
      var previous = SavvyWorldPalette.accentForPage(0);
      for (var p = 0.05; p <= 2.0; p += 0.05) {
        final next = SavvyWorldPalette.accentForPage(p);
        final dr = (next.r - previous.r).abs();
        final dg = (next.g - previous.g).abs();
        expect(dr < 0.1 && dg < 0.1, isTrue, reason: 'jump at page $p');
        previous = next;
      }
    });

    test('glow drift is bounded and monotonic across the pager', () {
      expect(WorldMotion.glowAlignmentX(0, 3), -0.5);
      expect(WorldMotion.glowAlignmentX(1, 3), 0);
      expect(WorldMotion.glowAlignmentX(2, 3), 0.5);
      expect(WorldMotion.glowAlignmentX(9, 3), 0.5);
      expect(WorldMotion.glowAlignmentX(0, 1), 0);
    });
  });

  group('world depth (pure)', () {
    test('settled page is exactly identity', () {
      for (var i = 0; i < 3; i++) {
        expect(WorldMotion.depthScale(i.toDouble(), i), 1.0);
        expect(WorldMotion.depthShift(i.toDouble(), i), 0.0);
        expect(WorldMotion.depthTransform(i.toDouble(), i), Matrix4.identity());
      }
    });

    test('displacement stays inside the subtle range', () {
      for (var page = -0.5; page <= 2.5; page += 0.05) {
        for (var i = 0; i < 3; i++) {
          final s = WorldMotion.depthScale(page, i);
          expect(s, inInclusiveRange(0.985, 1.0));
          expect(
            WorldMotion.depthShift(page, i).abs(),
            lessThanOrEqualTo(12.0),
          );
        }
      }
      expect(WorldMotion.depthScale(1.0, 0), WorldMotion.adjacentScale);
      expect(WorldMotion.depthScale(0.5, 0), closeTo(0.994, 1e-9));
    });

    test('nav indicator tracks the fractional page', () {
      const w = 300.0;
      expect(WorldMotion.navIndicatorCenter(0, 3, w), 50);
      expect(WorldMotion.navIndicatorCenter(0.5, 3, w), 100);
      expect(WorldMotion.navIndicatorCenter(1, 3, w), 150);
      expect(WorldMotion.navIndicatorCenter(1.5, 3, w), 200);
      expect(WorldMotion.navIndicatorCenter(2, 3, w), 250);
      expect(WorldMotion.navIndicatorCenter(7, 3, w), 250);
    });
  });

  group('world card transform (pure)', () {
    test('settled card is exactly identity', () {
      for (var i = 0; i < 3; i++) {
        expect(WorldMotion.cardTransform(i.toDouble(), i), Matrix4.identity());
        expect(WorldMotion.cardOpacity(i.toDouble(), i), 1.0);
      }
    });

    test(
      'a card a page away is rotated, scaled and shifted — restrainedly',
      () {
        final m = WorldMotion.cardTransform(0.5, 1);
        expect(m, isNot(Matrix4.identity()));
        // Y-rotation shows up in the x/z cross terms; perspective in (3,2).
        expect(m.storage[2].abs(), greaterThan(0.0));
        expect(m.storage[11], closeTo(WorldMotion.cardPerspective, 1e-4));
        for (var page = -0.5; page <= 2.5; page += 0.1) {
          for (var i = 0; i < 3; i++) {
            final offset = WorldMotion.cardOffset(page, i);
            expect(
              (offset * WorldMotion.cardMaxRotation).abs(),
              lessThanOrEqualTo(0.17),
            );
            expect(
              WorldMotion.cardOpacity(page, i),
              inInclusiveRange(WorldMotion.cardAdjacentOpacity, 1.0),
            );
          }
        }
      },
    );

    test('reduce motion: identity transform at every page position', () {
      for (var page = 0.0; page <= 2.0; page += 0.25) {
        for (var i = 0; i < 3; i++) {
          expect(
            WorldMotion.cardTransform(page, i, reduceMotion: true),
            Matrix4.identity(),
            reason: 'page $page card $i',
          );
        }
      }
    });
  });

  group('WorldCardPager (real PageView)', () {
    late PageController controller;
    var builds = 0;

    Widget host({bool reduceMotion = false}) {
      controller = PageController();
      return MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
        home: Scaffold(
          body: WorldCardPager(
            controller: controller,
            selectedIndex: 0,
            onSelected: (_) {},
            pages: [
              Builder(
                builder: (context) {
                  builds++;
                  return const Text('p0');
                },
              ),
              const Text('p1'),
              const Text('p2'),
            ],
          ),
        ),
      );
    }

    Transform cardTransform(WidgetTester tester, int index) => tester
        .widget<Transform>(find.byKey(ValueKey('world-card-transform-$index')));

    Future<void> dragTo(WidgetTester tester, double page) async {
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      controller.position.jumpTo(page * width);
      await tester.pump();
    }

    setUp(() => builds = 0);

    testWidgets('settled card is identity; neighbours get the 3D treatment', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      var t = cardTransform(tester, 0).transform;
      expect(t, Matrix4.identity());

      await dragTo(tester, 0.5);
      for (final index in [0, 1]) {
        final m = cardTransform(tester, index).transform;
        expect(
          m.storage[11],
          closeTo(WorldMotion.cardPerspective, 1e-4),
          reason: '$index',
        );
        expect(m.storage[0], lessThan(1.0), reason: '$index');
      }

      await dragTo(tester, 1.0);
      t = cardTransform(tester, 1).transform;
      expect(t, Matrix4.identity(), reason: 'returns to identity on settle');
    });

    testWidgets('card content is not rebuilt while the pager moves', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      final before = builds;
      for (final p in [0.2, 0.4, 0.6, 0.8]) {
        await dragTo(tester, p);
      }
      expect(builds, before, reason: 'transform wraps a cached child');
    });

    testWidgets(
      'reduced motion: the sliding pager is not built at all (no PageView, no transforms)',
      (tester) async {
        await tester.pumpWidget(host(reduceMotion: true));

        expect(find.byType(PageView), findsNothing);
        for (final index in [0, 1, 2]) {
          expect(
            find.byKey(ValueKey('world-card-transform-$index')),
            findsNothing,
          );
        }
        expect(
          find.byKey(const Key('world-card-reduced-pager')),
          findsOneWidget,
        );
        expect(find.text('p0'), findsOneWidget);
      },
    );

    testWidgets('lays out at 320x568 with 2x text without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(2),
          ),
          child: host(),
        ),
      );
      await dragTo(tester, 0.5);
      expect(tester.takeException(), isNull);
    });
  });
}

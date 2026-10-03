import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/app/world_shell.dart';
import 'package:savvy/core/design/world_motion.dart';
import 'package:savvy/core/design/world_palette.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/widgets/universal_command_launcher.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';

import 'support/fake_voice.dart';
import 'support/northstar_fixtures.dart';

/// Records `HapticFeedback` calls (type strings such as
/// `HapticFeedbackType.selectionClick`).
List<String> _captureHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add(call.arguments as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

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

  group('WorldShell (real PageView)', () {
    late PageController controller;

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
        home: WorldShell(
          controller: controller,
          currentIndex: 0,
          onPageChanged: (_) {},
          onSelect: (_) {},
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
    }

    Transform pageTransform(WidgetTester tester, String label) =>
        tester.widget<Transform>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Transform))
              .first,
        );

    Future<void> dragTo(WidgetTester tester, double page) async {
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      controller.position.jumpTo(page * width);
      await tester.pump();
    }

    testWidgets('settled page transform is identity; adjacent is subtle', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      var t = pageTransform(tester, 'p0').transform;
      expect(t.storage[0], 1.0);
      expect(t.storage[12], 0.0);

      await dragTo(tester, 0.5);
      for (final label in ['p0', 'p1']) {
        final m = pageTransform(tester, label).transform;
        expect(m.storage[0], inInclusiveRange(0.985, 1.0), reason: label);
        expect(m.storage[12].abs(), lessThanOrEqualTo(10.0), reason: label);
        expect(m.storage[0], lessThan(1.0), reason: label);
      }

      await dragTo(tester, 1.0);
      t = pageTransform(tester, 'p1').transform;
      expect(t.storage[0], 1.0, reason: 'returns to identity on settle');
      expect(t.storage[12], 0.0);
    });

    testWidgets('page content is not rebuilt while the pager moves', (
      tester,
    ) async {
      var builds = 0;
      controller = PageController();
      await tester.pumpWidget(
        MaterialApp(
          home: WorldShell(
            controller: controller,
            currentIndex: 0,
            onPageChanged: (_) {},
            onSelect: (_) {},
            destinations: const [
              WorldDestination(
                icon: Icons.today_outlined,
                selectedIcon: Icons.today_rounded,
                label: 'A',
              ),
              WorldDestination(
                icon: Icons.shopping_cart_outlined,
                selectedIcon: Icons.shopping_cart_rounded,
                label: 'B',
              ),
            ],
            pages: [
              Builder(
                builder: (context) {
                  builds++;
                  return const Text('heavy');
                },
              ),
              const Text('other'),
            ],
          ),
        ),
      );
      final before = builds;
      for (final p in [0.2, 0.4, 0.6, 0.8]) {
        await dragTo(tester, p);
      }
      expect(builds, before, reason: 'depth wraps a cached child');
    });

    testWidgets('reduced motion: depth is identity even mid-drag', (
      tester,
    ) async {
      await tester.pumpWidget(host(reduceMotion: true));
      await dragTo(tester, 0.5);
      for (final label in ['p0', 'p1']) {
        final m = pageTransform(tester, label).transform;
        expect(m.storage[0], 1.0, reason: label);
        expect(m.storage[12], 0.0, reason: label);
      }
    });

    testWidgets('nav indicator follows the fractional page with the accent', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      final navWidth = tester.getSize(find.byType(WorldNavBar)).width;
      final indicator = find.byKey(const Key('world-nav-indicator'));

      for (final page in [0.0, 0.5, 1.0, 1.5, 2.0]) {
        await dragTo(tester, page);
        expect(
          tester.getCenter(indicator).dx,
          closeTo(WorldMotion.navIndicatorCenter(page, 3, navWidth), 0.01),
          reason: 'page $page',
        );
        final box = tester.widget<DecoratedBox>(indicator);
        expect(
          (box.decoration as BoxDecoration).color,
          SavvyWorldPalette.accentForPage(page),
          reason: 'page $page',
        );
      }
    });

    testWidgets('nav indicator is not a tap target or semantic node', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      expect(
        find.ancestor(
          of: find.byKey(const Key('world-nav-indicator')),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
      expect(find.text('Heute'), findsOneWidget);
    });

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

  group('command launcher', () {
    Future<ProviderContainer> pumpLauncher(WidgetTester tester) async {
      final container = ProviderContainer(
        overrides: [
          commandRepositoryProvider.overrideWithValue(FakeCommandRepository()),
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          audioRecorderBackendProvider.overrideWithValue(
            FakeAudioRecorderBackend(),
          ),
          transcriptionRepositoryProvider.overrideWithValue(
            FakeTranscriptionRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(),
              bottomNavigationBar: UniversalCommandLauncher(),
            ),
          ),
        ),
      );
      return container;
    }

    Color ring(WidgetTester tester) {
      final mic = tester.widget<Container>(
        find.byKey(const Key('universal-command-mic')),
      );
      return ((mic.decoration! as BoxDecoration).border! as Border).top.color;
    }

    testWidgets('keeps its label and follows the root world accent', (
      tester,
    ) async {
      final container = await pumpLauncher(tester);
      expect(
        find.bySemanticsLabel('Befehl per Sprache oder Text'),
        findsOneWidget,
      );
      expect(ring(tester), AppColors.green.withValues(alpha: 0.6));

      container.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
      await tester.pump();
      expect(ring(tester), AppColors.yellow.withValues(alpha: 0.6));

      container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
      await tester.pump();
      expect(ring(tester), AppColors.red.withValues(alpha: 0.6));
    });

    testWidgets('a tap gives one light haptic and opens the command sheet', (
      tester,
    ) async {
      final haptics = _captureHaptics(tester);
      await pumpLauncher(tester);
      expect(haptics, isEmpty, reason: 'no haptic on build / rebuild');

      await tester.tap(find.byKey(const Key('universal-command-launcher')));
      await tester.pumpAndSettle();
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      expect(find.byKey(const Key('universal-command-input')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('does not animate on its own (no idle loop)', (tester) async {
      await pumpLauncher(tester);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('reduced motion: tap works and unmounts cleanly', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          commandRepositoryProvider.overrideWithValue(FakeCommandRepository()),
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          audioRecorderBackendProvider.overrideWithValue(
            FakeAudioRecorderBackend(),
          ),
          transcriptionRepositoryProvider.overrideWithValue(
            FakeTranscriptionRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: true),
                  child: child!,
                ),
            home: const Scaffold(
              body: SizedBox.expand(),
              bottomNavigationBar: UniversalCommandLauncher(),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('universal-command-launcher')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('universal-command-input')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });

    testWidgets('lays out at 320x568 with 2x text', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [activeWorkspaceIdProvider.overrideWithValue('ws-1')],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
            home: const Scaffold(
              bottomNavigationBar: UniversalCommandLauncher(),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

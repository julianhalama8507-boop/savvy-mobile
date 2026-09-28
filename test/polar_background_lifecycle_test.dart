import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/preauth/widgets/polar_background.dart';

/// POL-57 Phase 5 — regression coverage for the real-device lifecycle
/// crash ("Looking up a deactivated widget's ancestor is unsafe",
/// originating in `_PolarBackgroundState.dispose` via a lazily-constructed
/// `AnimationController`).
///
/// The bug only reproduced when `didChangeDependencies`/`build` never
/// happened to touch the `_drift` field before `dispose` did — i.e.
/// exactly `minimal` intensity or reduced motion, where the drift
/// animation never starts. Every case below mounts, then IMMEDIATELY
/// unmounts (no `pumpAndSettle` in between, so any animation the widget
/// starts is still mid-flight at teardown — the scenario most likely to
/// expose a lifecycle ordering bug) and asserts no exception was thrown.
void main() {
  Future<void> mountAndUnmount(
    WidgetTester tester, {
    required PolarWorldIntensity intensity,
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: PolarBackground(intensity: intensity),
        ),
      ),
    );
    await tester.pump();
    // Unmount immediately by replacing the whole widget tree — the
    // scenario that used to crash: dispose() running before anything had
    // ever accessed `_drift`.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  }

  testWidgets('minimal intensity: mount/unmount produces no exception', (
    tester,
  ) async {
    await mountAndUnmount(tester, intensity: PolarWorldIntensity.minimal);
  });

  testWidgets(
    'reduced motion (rich intensity): mount/unmount produces no exception',
    (tester) async {
      await mountAndUnmount(
        tester,
        intensity: PolarWorldIntensity.rich,
        reduceMotion: true,
      );
    },
  );

  testWidgets(
    'reduced motion (quiet intensity): mount/unmount produces no exception',
    (tester) async {
      await mountAndUnmount(
        tester,
        intensity: PolarWorldIntensity.quiet,
        reduceMotion: true,
      );
    },
  );

  testWidgets(
    'normal rich rendering (animation in flight at teardown): mount/unmount '
    'produces no exception',
    (tester) async {
      await mountAndUnmount(tester, intensity: PolarWorldIntensity.rich);
    },
  );

  testWidgets(
    'normal quiet rendering (animation in flight at teardown): mount/unmount '
    'produces no exception',
    (tester) async {
      await mountAndUnmount(tester, intensity: PolarWorldIntensity.quiet);
    },
  );

  testWidgets(
    'a full settle (drift animation actually completes) still disposes '
    'cleanly',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PolarBackground(intensity: PolarWorldIntensity.rich),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}

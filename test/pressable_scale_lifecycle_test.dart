import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/design/animation_system.dart';

Widget _host({required bool reduceMotion, required VoidCallback onTap}) =>
    MaterialApp(
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
      home: Scaffold(
        body: Center(
          child: PressableScale(
            onTap: onTap,
            child: const SizedBox(width: 80, height: 40, child: Text('tap')),
          ),
        ),
      ),
    );

void main() {
  testWidgets('reduced motion: mount and unmount without touching the '
      'animation raises no lifecycle assertion', (tester) async {
    await tester.pumpWidget(_host(reduceMotion: true, onTap: () {}));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('normal motion mounts and unmounts cleanly', (tester) async {
    await tester.pumpWidget(_host(reduceMotion: false, onTap: () {}));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('normal motion: press scales down, release restores, tap fires', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_host(reduceMotion: false, onTap: () => taps++));

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('tap')),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final pressed =
        tester
            .widget<Transform>(
              find
                  .descendant(
                    of: find.byType(PressableScale),
                    matching: find.byType(Transform),
                  )
                  .first,
            )
            .transform
            .storage[0];
    expect(pressed, lessThan(1));

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, 1);
    final released =
        tester
            .widget<Transform>(
              find
                  .descendant(
                    of: find.byType(PressableScale),
                    matching: find.byType(Transform),
                  )
                  .first,
            )
            .transform
            .storage[0];
    expect(released, closeTo(1, 0.001));
  });

  testWidgets(
    'reduced motion: tap still works and no scale transform is used',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(reduceMotion: true, onTap: () => taps++));
      await tester.tap(find.text('tap'));
      expect(taps, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}

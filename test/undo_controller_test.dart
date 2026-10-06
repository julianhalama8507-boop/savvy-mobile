import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/undo/undo_button.dart';
import 'package:savvy/features/undo/undo_controller.dart';

SessionData _session(String workspaceId, {int userId = 1}) => SessionData(
  userId: userId,
  email: 'u@example.com',
  displayName: 'U',
  workspaceId: workspaceId,
  workspaces: [
    WorkspaceSummary(
      id: workspaceId,
      name: workspaceId,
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
  Future<SessionData?> build() async => _session('ws-1');

  void switchWorkspace(String id) => state = AsyncData(_session(id));
  void signOut() => state = const AsyncData<SessionData?>(null);
}

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [sessionControllerProvider.overrideWith(_Session.new)],
  );
  addTearDown(container.dispose);
  container.listen(undoControllerProvider, (_, _) {});
  return container;
}

Future<ProviderContainer> _ready(WidgetTester tester) async {
  final container = _container();
  await container.read(sessionControllerProvider.future);
  return container;
}

void main() {
  group('UndoController', () {
    testWidgets('is hidden until a reversible mutation registers an action', (
      tester,
    ) async {
      final container = await _ready(tester);
      expect(container.read(undoControllerProvider).visible, isFalse);

      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});

      expect(container.read(undoControllerProvider).visible, isTrue);
      expect(container.read(undoControllerProvider).current!.label, 'Milch');
      container.read(undoControllerProvider.notifier).clear();
    });

    testWidgets('expires no later than 10 seconds and destroys the handle', (
      tester,
    ) async {
      final container = await _ready(tester);
      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});

      await tester.pump(const Duration(seconds: 9, milliseconds: 900));
      expect(container.read(undoControllerProvider).visible, isTrue);
      await tester.pump(const Duration(milliseconds: 200));
      expect(container.read(undoControllerProvider).visible, isFalse);
      expect(UndoController.window, const Duration(seconds: 10));
    });

    testWidgets(
      'a new mutation cancels the old timer and replaces the handle',
      (tester) async {
        final container = await _ready(tester);
        final undo = container.read(undoControllerProvider.notifier);
        var firstReverted = 0, secondReverted = 0;
        undo.register(label: 'erste', revert: () async => firstReverted++);
        final firstId = container.read(undoControllerProvider).current!.id;

        await tester.pump(const Duration(seconds: 6));
        undo.register(label: 'zweite', revert: () async => secondReverted++);
        final second = container.read(undoControllerProvider).current!;
        expect(second.id, isNot(firstId));
        expect(second.label, 'zweite');

        // The first window would have ended here - the second one is fresh.
        await tester.pump(const Duration(seconds: 5));
        expect(container.read(undoControllerProvider).visible, isTrue);
        expect(container.read(undoControllerProvider).current!.label, 'zweite');

        await container.read(undoControllerProvider.notifier).undo();
        expect(
          (firstReverted, secondReverted),
          (0, 1),
          reason: 'only the newest handle exists',
        );

        // ... and the second window itself is a full, fresh 10 seconds.
        undo.register(label: 'dritte', revert: () async {});
        await tester.pump(const Duration(seconds: 10, milliseconds: 100));
        expect(container.read(undoControllerProvider).visible, isFalse);
      },
    );

    testWidgets(
      'a successful undo hides the X immediately and reverts exactly once',
      (tester) async {
        final container = await _ready(tester);
        final undo = container.read(undoControllerProvider.notifier);
        var reverted = 0;
        undo.register(label: 'Milch', revert: () async => reverted++);

        final first = undo.undo();
        final doubleTap = undo.undo();
        expect(await first, isTrue);
        expect(
          await doubleTap,
          isFalse,
          reason: 'a double tap never reverts twice',
        );

        expect(reverted, 1);
        expect(container.read(undoControllerProvider).visible, isFalse);
        expect(container.read(undoControllerProvider).reverting, isFalse);
      },
    );

    testWidgets(
      'a failed revert is reported and the spent handle is not retried blindly',
      (tester) async {
        final container = await _ready(tester);
        final undo = container.read(undoControllerProvider.notifier);
        undo.register(
          label: 'Milch',
          revert: () async => throw StateError('server said no'),
        );

        expect(await undo.undo(), isFalse);

        final state = container.read(undoControllerProvider);
        expect(state.visible, isFalse);
        expect(state.error, isNotNull);
        expect(
          state.error,
          isNot(contains('server said no')),
          reason: 'no raw exception text',
        );
        undo.dismissError();
        expect(container.read(undoControllerProvider).error, isNull);
      },
    );

    testWidgets('logout clears the Undo immediately', (tester) async {
      final container = await _ready(tester);
      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});

      (container.read(sessionControllerProvider.notifier) as _Session)
          .signOut();
      await tester.pump();

      expect(container.read(undoControllerProvider).visible, isFalse);
    });

    testWidgets('a workspace switch clears the Undo immediately', (
      tester,
    ) async {
      final container = await _ready(tester);
      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});

      (container.read(sessionControllerProvider.notifier) as _Session)
          .switchWorkspace('ws-2');
      await tester.pump();

      expect(container.read(undoControllerProvider).visible, isFalse);
    });

    testWidgets(
      'an in-flight revert cannot hide a NEWER action that replaced it',
      (tester) async {
        final container = await _ready(tester);
        final undo = container.read(undoControllerProvider.notifier);
        final gate = Completer<void>();
        undo.register(label: 'alt', revert: () => gate.future);

        final reverting = undo.undo();
        await tester.pump();
        undo.register(label: 'neu', revert: () async {});
        gate.complete();
        await reverting;

        expect(container.read(undoControllerProvider).current?.label, 'neu');
        container.read(undoControllerProvider.notifier).clear();
      },
    );

    testWidgets(
      'disposing the container cancels the timer (no pending timers)',
      (tester) async {
        final container = ProviderContainer(
          overrides: [sessionControllerProvider.overrideWith(_Session.new)],
        );
        container.listen(undoControllerProvider, (_, _) {});
        await container.read(sessionControllerProvider.future);
        container
            .read(undoControllerProvider.notifier)
            .register(label: 'Milch', revert: () async {});
        container.dispose();
        // testWidgets fails the test if a Timer is still pending here.
      },
    );
  });

  group('UndoSlot', () {
    Future<ProviderContainer> pumpSlot(WidgetTester tester) async {
      final container = await _ready(tester);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: Column(children: [UndoSlot(), Expanded(child: SizedBox())]),
            ),
          ),
        ),
      );
      return container;
    }

    testWidgets('shows a red, tappable X only while an action is current', (
      tester,
    ) async {
      final container = await pumpSlot(tester);
      expect(find.byKey(const Key('undo-button')), findsNothing);
      expect(tester.getSize(find.byKey(const Key('undo-slot'))).height, 0);

      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('undo-button')), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.byKey(const Key('undo-button')),
      );
      expect(
        button.style?.backgroundColor?.resolve({}),
        const Color(0xFFEF4444),
      );
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.byTooltip('Rückgängig: Milch'), findsOneWidget);
      // Fully expire so no timer is pending.
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('tapping the X reverts the action and the slot collapses', (
      tester,
    ) async {
      final container = await pumpSlot(tester);
      var reverted = 0;
      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async => reverted++);
      await tester.pump(); // build; the size animation starts here
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const Key('undo-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(reverted, 1);
      expect(find.byKey(const Key('undo-button')), findsNothing);
    });
  });
}

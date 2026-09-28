import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/preauth/preauth_screen.dart';

import 'support/fake_auth_session.dart';

/// POL-57 Phase 3 — behavior coverage for the PreAuth entry flow: Cold
/// Open copy/CTAs, the Name step's validation, the Name -> Account morph,
/// the real registration call, the login-only return path, reduced
/// motion, and compact/keyboard-constrained layouts.

Future<FakeAuthRepository> pumpPreAuthScreen(
  WidgetTester tester, {
  bool reduceMotion = false,
}) async {
  final auth = FakeAuthRepository();
  final container = makePreAuthContainer(auth: auth);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder:
              (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduceMotion),
                child: const PreAuthScreen(),
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

void main() {
  group('Cold Open', () {
    testWidgets('shows the exact approved headline and both CTAs', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester);

      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );
      expect(find.text('Ja. Legen wir los.'), findsOneWidget);
      expect(find.text('Ich habe schon ein Konto'), findsOneWidget);
    });

    testWidgets('primary CTA moves to the Name step', (tester) async {
      await pumpPreAuthScreen(tester);

      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsNothing,
      );
    });

    testWidgets('secondary CTA enters the login-only flow', (tester) async {
      await pumpPreAuthScreen(tester);

      await tester.tap(find.text('Ich habe schon ein Konto'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, 'Anmelden'), findsOneWidget);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsNothing,
      );
    });
  });

  group('returning-user login-only flow', () {
    testWidgets('never exposes the legacy registration toggle/bypass', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ich habe schon ein Konto'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Konto erstellen'), findsNothing);
      expect(find.textContaining('Neu hier'), findsNothing);
      // Only the login form's two fields — no display-name field.
      expect(find.byType(TextFormField), findsNWidgets(2));
    });

    testWidgets('has a working back path to Cold Open', (tester) async {
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ich habe schon ein Konto'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );
    });
  });

  group('Name step', () {
    testWidgets('empty/whitespace-only name cannot continue', (tester) async {
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Weiter'),
      );
      expect(button.onPressed, isNull);
      // Submitting via the keyboard action also may not advance.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
    });

    testWidgets('a valid name proceeds to the Account step', (tester) async {
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Ada Lovelace');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();

      expect(find.text('Konto erstellen'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
    });

    testWidgets(
      'back action returns to Cold Open without losing app stability',
      (tester) async {
        await pumpPreAuthScreen(tester);
        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();

        expect(
          find.text('Bereit, weniger selbst überlegen zu müssen?'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Name -> Account registration', () {
    testWidgets('preserves the exact trimmed display name through to '
        'SessionController.register', (tester) async {
      final auth = await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '  Ada Lovelace  ');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'ada@example.com');
      await tester.enterText(fields.at(1), 'super-secret');
      await tester.tap(find.text('Konto erstellen'));
      await tester.pumpAndSettle();

      expect(auth.registerCallCount, 1);
      expect(auth.lastRegisterDisplayName, 'Ada Lovelace');
      expect(auth.lastRegisterEmail, 'ada@example.com');
      expect(auth.lastRegisterPassword, 'super-secret');
    });

    testWidgets(
      'a registration failure remains on the Account step and shows an error',
      (tester) async {
        final auth = await pumpPreAuthScreen(tester);
        auth.nextRegisterError = const ApiException(
          message: 'E-Mail bereits vergeben',
        );

        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Weiter'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'ada@example.com');
        await tester.enterText(fields.at(1), 'super-secret');
        await tester.tap(find.text('Konto erstellen'));
        await tester.pumpAndSettle();

        // Still on the Account step — never bounced back to Cold Open, never
        // pretends success — and the inline error is visible.
        expect(find.text('Konto erstellen'), findsWidgets);
        expect(find.text('E-Mail bereits vergeben'), findsOneWidget);
        // Entered fields are preserved, not cleared.
        expect(find.text('ada@example.com'), findsOneWidget);
      },
    );

    testWidgets(
      'a duplicate submit while loading performs no second register call',
      (tester) async {
        final auth = await pumpPreAuthScreen(tester);
        auth.registerGate = Completer<void>();

        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Weiter'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'ada@example.com');
        await tester.enterText(fields.at(1), 'super-secret');

        await tester.tap(find.widgetWithText(FilledButton, 'Konto erstellen'));
        await tester.pump(); // starts the (still-gated) register call.
        expect(auth.registerCallCount, 1);

        // The CTA now shows its loading state (its label swaps for a
        // spinner) and is disabled — a second tap on the same button must
        // not fire a second call.
        expect(find.text('Konto erstellen'), findsNothing);
        await tester.tap(find.byType(FilledButton), warnIfMissed: false);
        await tester.pump();
        expect(auth.registerCallCount, 1);

        auth.registerGate!.complete();
        await tester.pumpAndSettle();
        expect(auth.registerCallCount, 1);
      },
    );
  });

  group('reduced motion', () {
    testWidgets('renders all content correctly with animations disabled', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester, reduceMotion: true);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );

      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();
      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Ada Lovelace');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();

      expect(find.text('Konto erstellen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('responsive layout', () {
    testWidgets('a compact phone viewport produces no overflow on Cold Open', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(750, 1334); // iPhone SE @2x
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await pumpPreAuthScreen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );
    });

    testWidgets(
      'a keyboard-constrained viewport does not overflow the Account form',
      (tester) async {
        tester.view.physicalSize = const Size(750, 1334);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        await pumpPreAuthScreen(tester);
        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Weiter'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Simulate a keyboard covering roughly half the screen.
        tester.view.viewInsets = const FakeViewPadding(bottom: 700);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Konto erstellen'), findsOneWidget);
      },
    );
  });
}

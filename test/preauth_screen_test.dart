import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/features/preauth/preauth_screen.dart';
import 'package:savvy/features/preauth/widgets/calibration_line.dart';
import 'package:savvy/features/preauth/widgets/polar_background.dart';

import 'support/fake_auth_session.dart';

/// POL-57 Phase 3/4 — behavior coverage for the PreAuth entry flow: Cold
/// Open copy/CTAs, the Account -> Name order (credentials first), the
/// single real registration call, the login-only return path, reduced
/// motion, compact/keyboard-constrained layouts, and (Phase 4) the shared
/// visual world's intensity wiring. Deliberately behavior/layout-safety
/// tests, not golden/pixel tests — the artwork itself isn't asserted on.

Future<FakeAuthRepository> pumpPreAuthScreen(
  WidgetTester tester, {
  bool reduceMotion = false,
  double textScale = 1.0,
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
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: reduceMotion,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: const PreAuthScreen(),
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

/// Fills the Account step (already on screen) and continues to the Name
/// step.
Future<void> enterAccountAndContinue(
  WidgetTester tester, {
  String email = 'ada@example.com',
  String password = 'super-secret',
}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), email);
  await tester.enterText(fields.at(1), password);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Weiter'));
  await tester.pumpAndSettle();
}

/// Cold Open -> Account -> Name.
Future<void> goToNameStep(WidgetTester tester) async {
  await tester.tap(find.text('Ja. Legen wir los.'));
  await tester.pumpAndSettle();
  await enterAccountAndContinue(tester);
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

    testWidgets('primary CTA moves to the Account step (credentials first)', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester);

      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      expect(find.text('Wie erreichen wir dich?'), findsOneWidget);
      expect(find.text('Wie dürfen wir dich nennen?'), findsNothing);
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

  group('Account step (first)', () {
    testWidgets('invalid credentials cannot continue', (tester) async {
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Weiter'));
      await tester.pumpAndSettle();
      expect(find.text('Gültige E-Mail eingeben'), findsOneWidget);
      expect(find.text('Mindestens 8 Zeichen'), findsOneWidget);
      expect(find.text('Wie erreichen wir dich?'), findsOneWidget);
    });

    testWidgets('valid credentials proceed to the Name step and never '
        'register yet', (tester) async {
      final auth = await pumpPreAuthScreen(tester);
      await goToNameStep(tester);

      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Konto erstellen'),
        findsOneWidget,
      );
      expect(auth.registerCallCount, 0);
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

  group('Name step (last) and registration', () {
    testWidgets('empty/whitespace-only name cannot register', (tester) async {
      final auth = await pumpPreAuthScreen(tester);
      await goToNameStep(tester);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Konto erstellen'),
      );
      expect(button.onPressed, isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
      expect(auth.registerCallCount, 0);
    });

    testWidgets('registers exactly once with the credentials and the exact '
        'trimmed name', (tester) async {
      final auth = await pumpPreAuthScreen(tester);
      await goToNameStep(tester);

      await tester.enterText(find.byType(TextField), '  Ada Lovelace  ');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Konto erstellen'));
      await tester.pumpAndSettle();

      expect(auth.registerCallCount, 1);
      expect(auth.lastRegisterDisplayName, 'Ada Lovelace');
      expect(auth.lastRegisterEmail, 'ada@example.com');
      expect(auth.lastRegisterPassword, 'super-secret');
    });

    testWidgets('back to Account keeps the credentials and the typed name', (
      tester,
    ) async {
      final auth = await pumpPreAuthScreen(tester);
      await goToNameStep(tester);
      await tester.enterText(find.byType(TextField), 'Ada');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Wie erreichen wir dich?'), findsOneWidget);
      expect(find.text('ada@example.com'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Weiter'));
      await tester.pumpAndSettle();
      expect(find.text('Ada'), findsOneWidget);
      expect(auth.registerCallCount, 0);
    });

    testWidgets(
      'a registration failure stays on the Name step, shows the error and '
      'preserves every input',
      (tester) async {
        final auth = await pumpPreAuthScreen(tester);
        auth.nextRegisterError = const ApiException(
          message: 'E-Mail bereits vergeben',
        );
        await goToNameStep(tester);
        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Konto erstellen'));
        await tester.pumpAndSettle();

        expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
        expect(find.text('E-Mail bereits vergeben'), findsOneWidget);
        expect(find.text('Ada Lovelace'), findsOneWidget);

        // The user can go back to fix the e-mail; the credentials are kept.
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        expect(find.text('ada@example.com'), findsOneWidget);
      },
    );

    testWidgets(
      'a duplicate submit while loading performs no second register call',
      (tester) async {
        final auth = await pumpPreAuthScreen(tester);
        auth.registerGate = Completer<void>();
        await goToNameStep(tester);
        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Konto erstellen'));
        await tester.pump(); // starts the (still-gated) register call.
        expect(auth.registerCallCount, 1);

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
      expect(find.text('Wie erreichen wir dich?'), findsOneWidget);

      await enterAccountAndContinue(tester);
      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('responsive layout and keyboard', () {
    void phone(WidgetTester tester, [Size size = const Size(750, 1334)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('a compact phone viewport produces no overflow on Cold Open', (
      tester,
    ) async {
      phone(tester);
      await pumpPreAuthScreen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );
    });

    testWidgets('compact viewport: no overflow on Account and Name steps', (
      tester,
    ) async {
      phone(tester);
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(TextFormField), findsNWidgets(2));

      await enterAccountAndContinue(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Wie dürfen wir dich nennen?'), findsOneWidget);
    });

    for (final step in ['account', 'name']) {
      testWidgets(
        'a keyboard covering half the screen does not overflow the $step '
        'step; the CTA stays reachable and the world background is not '
        'resized',
        (tester) async {
          phone(tester);
          await pumpPreAuthScreen(tester);
          await tester.tap(find.text('Ja. Legen wir los.'));
          await tester.pumpAndSettle();
          if (step == 'name') await enterAccountAndContinue(tester);

          final backgroundBefore = tester.getSize(find.byType(PolarBackground));

          tester.view.viewInsets = const FakeViewPadding(bottom: 700);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          // The Polar world must keep its full size — a resized body is
          // exactly what exposes the page background ("black void").
          expect(
            tester.getSize(find.byType(PolarBackground)),
            backgroundBefore,
          );

          final ctaLabel = step == 'account' ? 'Weiter' : 'Konto erstellen';
          final cta = find.widgetWithText(FilledButton, ctaLabel);
          await tester.ensureVisible(cta);
          await tester.pumpAndSettle();
          final visibleBottom =
              (tester.view.physicalSize.height - 700) /
              tester.view.devicePixelRatio;
          expect(
            tester.getBottomLeft(cta).dy,
            lessThanOrEqualTo(visibleBottom),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('an extreme keyboard inset never produces a negative-height '
        'layout', (tester) async {
      phone(tester, const Size(750, 1000));
      await pumpPreAuthScreen(tester);
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      tester.view.viewInsets = const FakeViewPadding(bottom: 960);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Name step does not summon the keyboard on Web', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester);
      await goToNameStep(tester);
      final field = tester.widget<TextField>(find.byType(TextField));
      // Native may autofocus; Web must not.
      if (kIsWeb) expect(field.focusNode!.hasFocus, isFalse);
    });
  });

  group('secondary CTA legibility', () {
    double luminance(Color c) => c.computeLuminance();
    double contrast(Color a, Color b) {
      final l1 = luminance(a), l2 = luminance(b);
      final hi = l1 > l2 ? l1 : l2, lo = l1 > l2 ? l2 : l1;
      return (hi + 0.05) / (lo + 0.05);
    }

    testWidgets(
      '"Ich habe schon ein Konto" is readable against the snow ground it sits on',
      (tester) async {
        await pumpPreAuthScreen(tester);
        final button = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Ich habe schon ein Konto'),
        );
        final fg = button.style!.foregroundColor!.resolve(<WidgetState>{})!;
        expect(contrast(fg, AppColors.frostForeground), greaterThanOrEqualTo(4.5));
      },
    );
  });

  group('CTA visibility and accessibility', () {
    testWidgets(
      'the primary and secondary Cold Open CTAs are visible, enabled and tappable',
      (tester) async {
        await pumpPreAuthScreen(tester);

        final primary = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Ja. Legen wir los.'),
        );
        expect(primary.onPressed, isNotNull);

        final secondary = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Ich habe schon ein Konto'),
        );
        expect(secondary.onPressed, isNotNull);

        // The headline is exposed as a semantic header, not decorative-only.
        final headlineSemanticsWidget = tester.widget<Semantics>(
          find
              .ancestor(
                of: find.text('Bereit, weniger selbst überlegen zu müssen?'),
                matching: find.byType(Semantics),
              )
              .first,
        );
        expect(headlineSemanticsWidget.properties.header, isTrue);
      },
    );
  });

  group('POL-57 Phase 4: shared visual world wiring', () {
    testWidgets(
      'Cold Open runs the rich PolarBackground intensity; Account/Name/login-only '
      'run the quiet intensity — the same world, calmer focus levels',
      (tester) async {
        await pumpPreAuthScreen(tester);
        expect(
          tester
              .widget<PolarBackground>(find.byType(PolarBackground))
              .intensity,
          PolarWorldIntensity.rich,
        );

        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PolarBackground>(find.byType(PolarBackground))
              .intensity,
          PolarWorldIntensity.quiet,
        );

        await enterAccountAndContinue(tester);
        expect(
          tester
              .widget<PolarBackground>(find.byType(PolarBackground))
              .intensity,
          PolarWorldIntensity.quiet,
        );

        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ich habe schon ein Konto'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PolarBackground>(find.byType(PolarBackground))
              .intensity,
          PolarWorldIntensity.quiet,
        );
      },
    );

    testWidgets('the top calibration line is present on every PreAuth stage', (
      tester,
    ) async {
      await pumpPreAuthScreen(tester);
      expect(find.byType(CalibrationLine), findsOneWidget);

      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();
      expect(find.byType(CalibrationLine), findsOneWidget);

      await enterAccountAndContinue(tester);
      expect(find.byType(CalibrationLine), findsOneWidget);
    });
  });

  group('POL-57 Phase 4 correction pass: Cold Open headline safety', () {
    const headline = 'Bereit, weniger selbst überlegen zu müssen?';
    // Mirrors ColdOpenView's own frozen shelf-peak fraction — the Frost
    // Shelf geometry itself is untouched by this pass, so this constant is
    // duplicated here deliberately rather than exported from production
    // code just for a test.
    const frostShelfPeakFraction = 0.635;
    const requiredSafetyGapPx = 28.0;

    testWidgets('a standard phone viewport produces no overflow on Cold Open', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpPreAuthScreen(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(headline), findsOneWidget);
    });

    testWidgets('Cold Open at text scale 1.35 produces no overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpPreAuthScreen(tester, textScale: 1.35);

      expect(tester.takeException(), isNull);
      expect(find.text(headline), findsOneWidget);
    });

    testWidgets(
      'the headline stays clear of the Frost Shelf on standard, compact, '
      'and text-scale-1.35 viewports',
      (tester) async {
        Future<void> assertHeadlineIsSafe(
          Size logicalSize,
          double scale,
        ) async {
          tester.view.physicalSize = logicalSize;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await pumpPreAuthScreen(tester, textScale: scale);
          expect(tester.takeException(), isNull);

          final headlineBottom = tester.getBottomLeft(find.text(headline)).dy;
          final shelfPeak = logicalSize.height * frostShelfPeakFraction;
          expect(
            shelfPeak - headlineBottom,
            greaterThanOrEqualTo(requiredSafetyGapPx),
            reason:
                'headline bottom ($headlineBottom) must stay at least '
                '$requiredSafetyGapPx px above the Frost Shelf peak '
                '($shelfPeak) at size $logicalSize, scale $scale',
          );
        }

        await assertHeadlineIsSafe(const Size(390, 844), 1.0);
        await assertHeadlineIsSafe(const Size(375, 667), 1.0);
        await assertHeadlineIsSafe(const Size(390, 844), 1.35);
      },
    );
  });
}

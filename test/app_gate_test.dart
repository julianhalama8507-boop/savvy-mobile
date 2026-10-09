import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/app/app_gate.dart';
import 'package:savvy/app/root_shell.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/widgets/async_view.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/auth/data/token_storage.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/onboarding/data/onboarding_repository.dart';
import 'package:savvy/features/onboarding/onboarding_screen.dart';
import 'package:savvy/features/onboarding/premium/premium_onboarding_screen.dart';
import 'package:savvy/features/onboarding/state/onboarding_status_controller.dart';
import 'package:savvy/features/preauth/preauth_screen.dart';
import 'package:savvy/features/preauth/widgets/brand_reveal_surface.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';

import 'onboarding_resume_controller_test.dart'
    show FakeOnboardingRepository, NoExperienceProfileRepository;
import 'support/fake_auth_session.dart';
import 'support/fake_session_controller.dart';

/// POL-57 Phase 3 — AppGate integration coverage for the new PreAuth
/// foundation. AppGate remains the sole root authority: these tests prove
/// the three gate outcomes (branded loading, PreAuth, existing onboarding
/// gate) without duplicating any auth/session state of their own.

/// An onboarding-status controller whose `build()` never completes — lets
/// a test observe "AppGate reached the authenticated _OnboardingGate"
/// without pulling in RootShell's/OnboardingScreen's full dependency tree.
class _NeverResolvingOnboardingStatusController
    extends OnboardingStatusController {
  @override
  Future<bool> build() => Completer<bool>().future;
}

void main() {
  testWidgets(
    'session loading renders the POLAWARE brand-reveal surface, not a bare spinner',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionControllerProvider.overrideWith(
              NeverResolvingSessionController.new,
            ),
          ],
          child: const MaterialApp(home: AppGate()),
        ),
      );
      await tester.pump();

      expect(find.byType(BrandRevealSurface), findsOneWidget);
      // The brand-reveal wordmark is a RichText (not a Text) so it can
      // deliberately opt out of the app theme's forced "Inter" family —
      // see BrandRevealSurface for why. `findRichText` is required for
      // find.text to see it.
      expect(find.text('POLAWARE', findRichText: true), findsOneWidget);
      expect(find.byType(PreAuthScreen), findsNothing);
    },
  );

  testWidgets(
    'POL-57 Phase 4 correction: the brand-reveal wordmark carries no text '
    'decoration (audit for the previously reported underline artifact)',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionControllerProvider.overrideWith(
              NeverResolvingSessionController.new,
            ),
          ],
          child: const MaterialApp(home: AppGate()),
        ),
      );
      await tester.pump();

      final wordmark = tester.widget<RichText>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == 'POLAWARE',
        ),
      );
      final span = wordmark.text as TextSpan;
      expect(span.style?.decoration, TextDecoration.none);
    },
  );

  testWidgets(
    'unauthenticated state renders PreAuthScreen, not a legacy screen directly',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionControllerProvider.overrideWith(
              UnauthenticatedSessionController.new,
            ),
          ],
          child: const MaterialApp(home: AppGate()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PreAuthScreen), findsOneWidget);
      expect(
        find.text('Bereit, weniger selbst überlegen zu müssen?'),
        findsOneWidget,
      );
    },
  );

  testWidgets('authenticated state still enters the existing onboarding gate', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionControllerProvider.overrideWith(FakeSessionController.new),
          onboardingStatusProvider.overrideWith(
            _NeverResolvingOnboardingStatusController.new,
          ),
        ],
        child: const MaterialApp(home: AppGate()),
      ),
    );
    await tester.pump();

    // _OnboardingGate is reached (its own AsyncView is showing its loading
    // state) and PreAuth/brand-reveal are never mounted for an
    // authenticated session.
    expect(find.byType(PreAuthScreen), findsNothing);
    expect(find.byType(BrandRevealSurface), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'a successful registration naturally carries AppGate from PreAuth into the '
    'onboarding gate — no manual navigation',
    (tester) async {
      final auth = FakeAuthRepository();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          workspaceRepositoryProvider.overrideWithValue(
            FakeWorkspaceRepository(),
          ),
          tokenStorageProvider.overrideWithValue(FakeTokenStorage()),
          onboardingStatusProvider.overrideWith(
            _NeverResolvingOnboardingStatusController.new,
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: AppGate()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PreAuthScreen), findsOneWidget);

      // Cold Open -> Account.
      await tester.tap(find.text('Ja. Legen wir los.'));
      await tester.pumpAndSettle();

      // Account -> Name.
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'ada@example.com');
      await tester.enterText(fields.at(1), 'super-secret');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();

      // Name -> register.
      await tester.enterText(find.byType(TextField), 'Ada Lovelace');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Konto erstellen'));
      // Not pumpAndSettle: the onboarding gate this lands on is deliberately
      // stuck in AsyncLoading (see _NeverResolvingOnboardingStatusController),
      // whose indeterminate CircularProgressIndicator never settles. A couple
      // of bounded pumps are enough to flush the register() call's async gap.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(auth.registerCallCount, 1);
      expect(container.read(sessionControllerProvider).value, isNotNull);
      // AppGate swapped PreAuthScreen out on its own by reacting to
      // sessionControllerProvider — the onboarding gate (still loading, by
      // design above) is now what's mounted.
      expect(find.byType(PreAuthScreen), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );

  group(
    'POL-57 Phase 5: Premium Onboarding V2 is the mandatory-onboarding root',
    () {
      testWidgets(
        'authenticated + incomplete onboarding renders PremiumOnboardingScreen, '
        'never the legacy OnboardingScreen',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: [
              fakeSessionOverride,
              sharedPreferencesProvider.overrideWithValue(prefs),
              onboardingRepositoryProvider.overrideWithValue(
                FakeOnboardingRepository(),
              ),
              profileRepositoryProvider.overrideWithValue(
                NoExperienceProfileRepository(),
              ),
            ],
          );
          addTearDown(container.dispose);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const MaterialApp(home: AppGate()),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(PremiumOnboardingScreen), findsOneWidget);
          expect(find.byType(OnboardingScreen), findsNothing);
          expect(find.byType(RootShell), findsNothing);
          expect(find.byType(PreAuthScreen), findsNothing);
        },
      );
    },
  );

  group('CTO verification pass: real AppGate-level auth-failure behavior', () {
    // These exercise the actual production path end to end — AppGate ->
    // sessionControllerProvider -> a real AsyncError with a previous
    // unauthenticated value -> AsyncView(skipError: true) -> PreAuth stays
    // mounted -> the inline error stays visible — through the REAL
    // SessionController, not a manually seeded AsyncValue.

    testWidgets(
      'A. a failed registration keeps AppGate on PreAuthScreen/Account with '
      'the inline error visible, never ErrorRetryView',
      (tester) async {
        final auth =
            FakeAuthRepository()
              ..nextRegisterError = const ApiException(
                message: 'E-Mail bereits vergeben',
              );
        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            workspaceRepositoryProvider.overrideWithValue(
              FakeWorkspaceRepository(),
            ),
            tokenStorageProvider.overrideWithValue(FakeTokenStorage()),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AppGate()),
          ),
        );
        await tester.pumpAndSettle();

        // Cold Open -> Account -> Name, through the real AppGate-mounted tree.
        await tester.tap(find.text('Ja. Legen wir los.'));
        await tester.pumpAndSettle();
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'ada@example.com');
        await tester.enterText(fields.at(1), 'super-secret');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Weiter'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Ada Lovelace');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Konto erstellen'));
        await tester.pumpAndSettle();

        expect(auth.registerCallCount, 1);
        // The real sessionControllerProvider state carries the exact
        // contract AppGate.skipError relies on.
        final state = container.read(sessionControllerProvider);
        expect(state.hasError, isTrue);
        expect(state.hasValue, isTrue);
        expect(state.value, isNull);

        // AppGate itself did NOT swap to the generic error/retry card.
        expect(find.byType(ErrorRetryView), findsNothing);
        // The user is still on PreAuthScreen, still on the (final) Name step.
        expect(find.byType(PreAuthScreen), findsOneWidget);
        expect(find.text('E-Mail bereits vergeben'), findsOneWidget);
        // The entered name was not cleared.
        expect(find.text('Ada Lovelace'), findsOneWidget);
      },
    );

    testWidgets(
      'B. a failed returning-user login keeps AppGate on the login-only '
      'flow with the inline error visible, never ErrorRetryView, and never '
      'exposes the legacy registration bypass',
      (tester) async {
        final auth =
            FakeAuthRepository()
              ..nextLoginError = const ApiException(
                message: 'Ungültige Anmeldedaten',
              );
        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            workspaceRepositoryProvider.overrideWithValue(
              FakeWorkspaceRepository(),
            ),
            tokenStorageProvider.overrideWithValue(FakeTokenStorage()),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AppGate()),
          ),
        );
        await tester.pumpAndSettle();

        // Cold Open -> existing-login, through the real AppGate-mounted tree.
        await tester.tap(find.text('Ich habe schon ein Konto'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'ada@example.com');
        await tester.enterText(fields.at(1), 'super-secret');
        await tester.tap(find.widgetWithText(FilledButton, 'Anmelden'));
        await tester.pumpAndSettle();

        final state = container.read(sessionControllerProvider);
        expect(state.hasError, isTrue);
        expect(state.hasValue, isTrue);
        expect(state.value, isNull);

        expect(find.byType(ErrorRetryView), findsNothing);
        expect(find.byType(PreAuthScreen), findsOneWidget);
        expect(find.text('Ungültige Anmeldedaten'), findsOneWidget);

        // Still login-only — no legacy registration bypass appeared.
        expect(find.textContaining('Konto erstellen'), findsNothing);
        expect(find.textContaining('Neu hier'), findsNothing);
      },
    );
  });
}

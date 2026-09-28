import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/design/motion.dart';
import '../core/widgets/async_view.dart';
import '../features/auth/state/session_controller.dart';
import '../features/onboarding/premium/premium_onboarding_screen.dart';
import '../features/onboarding/state/onboarding_status_controller.dart';
import '../features/preauth/preauth_screen.dart';
import '../features/preauth/widgets/brand_reveal_surface.dart';
import 'root_shell.dart';

/// Router guard for the app's two gates, checked in order:
///
///  1. **Auth** — `sessionControllerProvider`.
///     * Still resolving -> [BrandRevealSurface] (POL-57 Phase 3), shown for
///       exactly as long as session resolution genuinely takes — no
///       artificial minimum display time.
///     * `null` -> [PreAuthScreen] — the Cold Open -> Name -> Account
///       registration journey, or its login-only return path. Nothing
///       below this widget may read [activeWorkspaceIdProvider] or
///       [activeUserIdProvider] (both throw) until this resolves to a real
///       session, which is exactly why this check comes first and
///       everything else in the app is built underneath it, never beside
///       it.
///     * A genuine session error with no previous value (`hasValue ==
///       false`) -> the shared error/retry card (see [AsyncView]). A
///       failed login/register *attempt* is deliberately NOT treated as
///       this kind of error — see [AsyncView.skipError]'s doc comment —
///       so it never blows PreAuth off the screen; [AccountStepView] and
///       [LoginScreen] surface that failure inline themselves.
///  2. **Onboarding** — `has_completed_onboarding`. `false` -> traps the
///     user on [PremiumOnboardingScreen] (POL-57 / Premium Onboarding V2 —
///     back button disabled, no skip UI; see that file). `true` -> reveals
///     [RootShell] behind a "Magic Transition": the onboarding slides away
///     and fades out while the dashboard fades/slides in underneath.
///
///     The legacy multi-step `OnboardingScreen` is no longer reachable
///     from here — POL-57 Phase 5 replaced it as the mandatory-onboarding
///     destination for every authenticated, incomplete user. It may still
///     exist in the repository (kept for now for compatibility/history/
///     tests only) but [AppGate] never mounts it.
///
/// This widget — not `SavvyApp` — is the single place in the app that
/// decides which root screen is on screen. A successful login/register
/// never navigates manually: this widget alone reacts to
/// `sessionControllerProvider` and swaps [PreAuthScreen] for
/// [_OnboardingGate] once it resolves to a non-null [SessionData].
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);

    return AsyncView<SessionData?>(
      value: session,
      onRetry: () => ref.invalidate(sessionControllerProvider),
      loadingBuilder: (context) => const BrandRevealSurface(),
      skipError: true,
      builder: (context, sessionData) {
        if (sessionData == null) {
          return const PreAuthScreen(key: ValueKey('preauth'));
        }
        return const _OnboardingGate();
      },
    );
  }
}

/// The onboarding/dashboard gate, split out so it — and everything it
/// mounts — only ever exists underneath a confirmed [SessionData].
class _OnboardingGate extends ConsumerWidget {
  const _OnboardingGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(onboardingStatusProvider);

    return AsyncView<bool>(
      value: status,
      onRetry: () => ref.read(onboardingStatusProvider.notifier).refresh(),
      builder: (context, hasCompletedOnboarding) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 550),
        switchInCurve: Motion.pop,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          final isDashboard = child.key == const ValueKey('dashboard');
          // Onboarding (outgoing) slides up and away; dashboard (incoming)
          // fades, scales gently up from a hair below full size, and
          // slides into place on the "pop" curve — a restrained one-shot
          // success flourish (SPEC-011B Phase 2), still a single
          // AnimatedSwitcher and no new state machine.
          final slide = Tween<Offset>(
            begin: isDashboard ? Offset.zero : Offset.zero,
            end: isDashboard ? Offset.zero : const Offset(0, -0.08),
          ).animate(animation);
          final scale = isDashboard
              ? Tween<double>(begin: 0.96, end: 1).animate(animation)
              : const AlwaysStoppedAnimation<double>(1);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: slide,
              child: ScaleTransition(scale: scale, child: child),
            ),
          );
        },
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.center,
          children: [...previousChildren, if (currentChild != null) currentChild],
        ),
        child: hasCompletedOnboarding
            ? const RootShell(key: ValueKey('dashboard'))
            : const PremiumOnboardingScreen(key: ValueKey('onboarding')),
      ),
    );
  }
}

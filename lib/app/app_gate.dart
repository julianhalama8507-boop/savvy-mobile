import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/widgets/async_view.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/onboarding/state/onboarding_status_controller.dart';
import 'root_shell.dart';

/// Router guard for the mandatory "VVS-Diamant" onboarding flow (SPEC-004).
///
/// Watches `has_completed_onboarding`:
///  * `false` -> traps the user on [OnboardingScreen] (back button disabled,
///    no skip UI — see that file).
///  * `true`  -> reveals [RootShell] behind a "Magic Transition": the
///    onboarding slides away and fades out while the dashboard fades/slides
///    in underneath.
///
/// This widget — not [SavvyApp] — is the single place in the app that
/// decides which of the two root screens is on screen.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(onboardingStatusProvider);

    return AsyncView<bool>(
      value: status,
      onRetry: () => ref.read(onboardingStatusProvider.notifier).refresh(),
      builder: (context, hasCompletedOnboarding) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 550),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          final isDashboard = child.key == const ValueKey('dashboard');
          // Onboarding (outgoing) slides up and away; dashboard (incoming)
          // fades and scales gently into place — the "Magic Transition".
          final slide = Tween<Offset>(
            begin: isDashboard ? Offset.zero : Offset.zero,
            end: isDashboard ? Offset.zero : const Offset(0, -0.08),
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: slide, child: child),
          );
        },
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.center,
          children: [...previousChildren, if (currentChild != null) currentChild],
        ),
        child: hasCompletedOnboarding
            ? const RootShell(key: ValueKey('dashboard'))
            : const OnboardingScreen(key: ValueKey('onboarding')),
      ),
    );
  }
}

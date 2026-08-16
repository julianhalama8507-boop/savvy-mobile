import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/animation_system.dart';
import '../../core/design/motion.dart';
import '../../core/theme/app_colors.dart';
import 'state/onboarding_flow_controller.dart';
import 'steps/body_profile_step.dart';
import 'steps/kickstart_step.dart';
import 'steps/nutrition_baseline_step.dart';
import 'steps/profile_step.dart';
import 'steps/ready_step.dart';
import 'steps/setup_step.dart';
import 'steps/sync_step.dart';
import 'steps/welcome_step.dart';
import 'widgets/onboarding_progress_bar.dart';

/// Short contextual titles for the progress indicator -- deliberately not
/// numeric ("Schritt 2 von 8"). The welcome/ready bookends get their own
/// framing rather than counting them as a "step" at all.
///
/// SPEC-011C adds [OnboardingStep.bodyProfile] and
/// [OnboardingStep.nutritionBaseline] — the two real backend-required
/// prerequisites the funnel never collected before. The full step order is
/// `welcome → setup → bodyProfile → profile → nutritionBaseline → sync →
/// kickstart → ready` (eight steps total, six of them real
/// data-collecting steps — see `OnboardingStep`'s doc comment in
/// `onboarding_flow_controller.dart`).
const _stepTitles = {
  OnboardingStep.welcome: 'Willkommen',
  OnboardingStep.setup: 'Dein Haushalt',
  OnboardingStep.bodyProfile: 'Dein Körperprofil',
  OnboardingStep.profile: 'Deine Ernährung',
  OnboardingStep.nutritionBaseline: 'Dein Ernährungsziel',
  OnboardingStep.sync: 'Haushalt einladen',
  OnboardingStep.kickstart: 'Kühlschrank-Start',
  OnboardingStep.ready: 'Fertig',
};

/// Onboarding funnel (SPEC-004, reworked SPEC-011B Phase 3, extended
/// SPEC-011C).
///
/// * `PopScope(canPop: false)` disables the Android system back button --
///   there is no way out of this screen except completing the flow.
/// * There is deliberately no "skip"/"x" affordance anywhere in this widget
///   tree (see [OnboardingProgressBar]'s doc comment).
/// * [AppGate] only mounts this screen while
///   `onboardingStatusProvider` is `false`; once [OnboardingFlowController]
///   completes, the gate swaps it out for the dashboard.
///
/// The welcome/ready bookends surround six real data-collecting steps —
/// see [OnboardingStep]'s doc comment for why the bookends cost nothing on
/// the backend contract.
class OnboardingScreen extends ConsumerWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final controller = ref.read(onboardingFlowProvider.notifier);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              // Keeps onboarding from turning into an oversized desktop-like
              // form on tablets, without hardcoding a layout that could
              // overflow on small phones -- this is a *maximum*, not a
              // fixed size.
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                    child: OnboardingProgressBar(
                      progress: flow.dataProgress,
                      stepLabel: _stepTitles[flow.step]!,
                      segmentCount: flow.dataStepCount,
                      currentSegment: flow.dataStepIndex,
                    ),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: Motion.emphasized,
                      switchInCurve: Motion.emphasizedCurve,
                      switchOutCurve: Motion.standardCurve,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0.05, 0),
                            end: Offset.zero,
                          ).animate(CurvedAnimation(
                            parent: animation,
                            curve: Motion.emphasizedCurve,
                          )),
                          child: child,
                        ),
                      ),
                      child: KeyedSubtree(
                        key: ValueKey(flow.step),
                        child: switch (flow.step) {
                          OnboardingStep.welcome => const WelcomeStep(),
                          OnboardingStep.setup => const SetupStep(),
                          OnboardingStep.bodyProfile => const BodyProfileStep(),
                          OnboardingStep.profile => const ProfileStep(),
                          OnboardingStep.nutritionBaseline => const NutritionBaselineStep(),
                          OnboardingStep.sync => const SyncStep(),
                          OnboardingStep.kickstart => const KickstartStep(),
                          OnboardingStep.ready => const ReadyStep(),
                        },
                      ),
                    ),
                  ),
                  _BottomBar(flow: flow, controller: controller),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.flow, required this.controller});

  final OnboardingFlowState flow;
  final OnboardingFlowController controller;

  /// SPEC-011C correction (CTO finding 7): this used to be a second,
  /// independently maintained switch statement duplicating the exact same
  /// per-step validity rules `OnboardingFlowController.goNext()` enforced
  /// internally — the two had already drifted once (the `profile`/dietary
  /// step's required-selection rule was missing from one of them). Both
  /// now read the single canonical `OnboardingFlowState.canAdvance` getter.
  bool get _canAdvance => flow.canAdvance;

  String get _ctaLabel {
    if (flow.step == OnboardingStep.welcome) return 'Los geht\'s';
    if (flow.step == OnboardingStep.ready) return 'Meinen Tag starten';
    return 'Weiter';
  }

  /// `goNext()` performs a real network write for several steps (budget /
  /// body profile / dietary profile), so the CTA must show its loading
  /// state and be disabled for `isAdvancing` too, not only `isSubmitting`
  /// (the final `.../complete` call).
  bool get _isBusy => flow.isSubmitting || flow.isAdvancing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A failed step write (budget / body profile / dietary
            // profile / baseline calculate / baseline confirm) and a
            // failed final submit are shown here, and only here — see
            // `OnboardingFlowState.stepError`'s doc comment for why the
            // per-step widgets must not also render this.
            if (flow.submitError != null || flow.stepError != null) ...[
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: AppColors.error.withValues(alpha: 0.1),
                  border: Border.all(color: AppColors.error.withValues(alpha: 0.4)),
                ),
                child: Text(
                  flow.submitError ?? flow.stepError!,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
                ),
              ),
            ],
            Row(
              children: [
                if (!flow.isFirstStep)
                  SizedBox(
                    width: 110, // Zwingt den Button auf eine saubere, feste Breite in der Row
                    child: PressableScale(
                      onTap: _isBusy ? null : controller.goBack,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48), // Überschreibt das double.infinity aus dem App-Theme
                        ),
                        onPressed: _isBusy ? null : controller.goBack,
                        child: const Text('Zurück'),
                     ),
                    ),
                  ),
                if (!flow.isFirstStep) const SizedBox(width: 12),
                Expanded(
                  child: PressableScale(
                    onTap: !_canAdvance || _isBusy
                        ? null
                        : (flow.isLastStep ? controller.finish : controller.goNext),
                    child: FilledButton(
                      onPressed: !_canAdvance || _isBusy
                          ? null
                          : (flow.isLastStep ? controller.finish : controller.goNext),
                      child: AnimatedSwitcher(
                        duration: Motion.fast,
                        transitionBuilder: (child, animation) =>
                            FadeTransition(opacity: animation, child: child),
                        child: _isBusy
                            ? const SizedBox(
                                key: ValueKey('submitting'),
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.4, color: Colors.white),
                              )
                            : Text(_ctaLabel, key: ValueKey(_ctaLabel)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

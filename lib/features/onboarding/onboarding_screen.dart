import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import 'state/onboarding_flow_controller.dart';
import 'steps/kickstart_step.dart';
import 'steps/profile_step.dart';
import 'steps/setup_step.dart';
import 'steps/sync_step.dart';
import 'widgets/onboarding_progress_bar.dart';

const _stepTitles = {
  OnboardingStep.setup: 'Setup',
  OnboardingStep.profile: 'Profil',
  OnboardingStep.sync: 'Sync',
  OnboardingStep.kickstart: 'Kickstart',
};

/// The mandatory "VVS-Diamant" onboarding funnel (SPEC-004).
///
/// * `PopScope(canPop: false)` disables the Android system back button —
///   there is no way out of this screen except completing Step 4.
/// * There is deliberately no "skip"/"×" affordance anywhere in this widget
///   tree (see [OnboardingProgressBar]'s doc comment).
/// * [AppGate] only mounts this screen while
///   `onboardingStatusProvider` is `false`; once [OnboardingFlowController]
///   completes, the gate swaps it out for the dashboard.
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
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: OnboardingProgressBar(
                  progress: flow.progress,
                  stepLabel: _stepTitles[flow.step]!,
                  stepIndex: flow.stepIndex,
                  stepCount: OnboardingStep.values.length,
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.05, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(flow.step),
                    child: switch (flow.step) {
                      OnboardingStep.setup => const SetupStep(),
                      OnboardingStep.profile => const ProfileStep(),
                      OnboardingStep.sync => const SyncStep(),
                      OnboardingStep.kickstart => const KickstartStep(),
                    },
                  ),
                ),
              ),
              _BottomBar(flow: flow, controller: controller),
            ],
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

  bool get _canAdvance {
    // Only Step 1 has a hard validation rule (a name). Every later step has
    // safe defaults or is explicitly optional (Sync).
    if (flow.step == OnboardingStep.setup) return flow.draft.step1Valid;
    return true;
  }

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
            if (flow.submitError != null) ...[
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
                  flow.submitError!,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
                ),
              ),
            ],
            Row(
              children: [
                if (!flow.isFirstStep)
                  SizedBox(
                    width: 110, // Zwingt den Button auf eine saubere, feste Breite in der Row
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48), // Überschreibt das double.infinity aus dem App-Theme
                      ),
                      onPressed: flow.isSubmitting ? null : controller.goBack,
                      child: const Text('Zurück'),
                   ),
                  ),
                if (!flow.isFirstStep) const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: !_canAdvance || flow.isSubmitting
                        ? null
                        : (flow.isLastStep ? controller.finish : controller.goNext),
                    child: flow.isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                          )
                        : Text(flow.isLastStep ? 'Fertig einrichten' : 'Weiter'),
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

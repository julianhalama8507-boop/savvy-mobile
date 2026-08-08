import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';

/// Restrained progress indicator for the onboarding funnel.
///
/// SPEC-011B Phase 3: deliberately no "Schritt X von Y" text — a person
/// setting up a premium product doesn't need to count steps, just to sense
/// that setup is finite and see what's happening right now. A row of
/// segments (filled = done, one subtly emphasized = current) plus a short
/// contextual title communicates the same thing without feeling like a
/// form wizard.
///
/// Always rendered (even on the welcome/ready bookends, at 0%/100% fill)
/// so its presence never causes a layout jump between steps.
class OnboardingProgressBar extends StatelessWidget {
  const OnboardingProgressBar({
    super.key,
    required this.progress,
    required this.stepLabel,
    required this.segmentCount,
    required this.currentSegment,
  });

  /// 0.0-1.0, drives the segment fill animation.
  final double progress;

  /// Short contextual title for the step currently visible, e.g.
  /// "Dein Haushalt" -- not a numeric position.
  final String stepLabel;

  /// Number of real data-collecting steps (the welcome/ready bookends are
  /// not counted as segments).
  final int segmentCount;

  /// Index into the data steps, or -1 while on a bookend screen (no segment
  /// highlighted).
  final int currentSegment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSwitcher(
          duration: Motion.standard,
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: Text(
            stepLabel,
            key: ValueKey(stepLabel),
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.primaryAccent,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: List.generate(segmentCount, (i) {
            final isCurrent = i == currentSegment;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i == segmentCount - 1 ? 0 : 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: Container(
                    height: isCurrent ? 6 : 5,
                    color: AppColors.surfaceElevated,
                    alignment: Alignment.centerLeft,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(
                        begin: 0,
                        end: (progress * segmentCount - i).clamp(0.0, 1.0),
                      ),
                      duration: Motion.standard,
                      curve: Motion.standardCurve,
                      builder: (context, value, _) => FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: value,
                        child: Container(
                          decoration: const BoxDecoration(
                            gradient: AppColors.accentGradient,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

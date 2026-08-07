import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Sleek animated progress tracker shown at the top of the onboarding flow.
///
/// Deliberately has no back-chevron or "×" close affordance — SPEC-004
/// requires the funnel to have no skip UI while it's mandatory.
class OnboardingProgressBar extends StatelessWidget {
  const OnboardingProgressBar({
    super.key,
    required this.progress,
    required this.stepLabel,
    required this.stepIndex,
    required this.stepCount,
  });

  /// 0.0–1.0.
  final double progress;
  final String stepLabel;
  final int stepIndex;
  final int stepCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'SCHRITT ${stepIndex + 1} VON $stepCount',
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.textMuted,
                letterSpacing: 0.8,
              ),
            ),
            Text(
              stepLabel,
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.primaryAccent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Container(
            height: 8,
            color: AppColors.surfaceElevated,
            alignment: Alignment.centerLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress.clamp(0, 1)),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) {
                return FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: value,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: AppColors.accentGradient,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

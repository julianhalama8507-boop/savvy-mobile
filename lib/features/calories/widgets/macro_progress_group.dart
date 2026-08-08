import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../../today/models/today_models.dart';

/// Calorie + macro progress for the Nutrition world.
///
/// Renders exclusively from the canonical [MacroSummary] (the same payload
/// `MacroDonutCard` on Today reads) — no total or goal here is computed
/// from the individual log list, and no goal is a hardcoded constant: every
/// number on screen is a field straight off the backend response.
class MacroProgressGroup extends StatelessWidget {
  const MacroProgressGroup({super.key, required this.macros});

  final MacroSummary macros;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final calorieColor = macros.over ? AppColors.error : AppColors.accent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              macros.total.toStringAsFixed(0),
              style: theme.textTheme.headlineMedium
                  ?.copyWith(fontSize: 30, color: calorieColor),
            ),
            const SizedBox(width: Spacing.xs),
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                '/ ${macros.goal} kcal',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: Spacing.xs),
        Text(
          macros.over
              ? '${(-macros.remaining).toStringAsFixed(0)} kcal über dem Ziel'
              : '${macros.remaining.toStringAsFixed(0)} kcal übrig',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: Spacing.lg),
        _MacroBar(
          label: 'Protein',
          valueG: macros.protein,
          goalG: macros.proteinGoal,
          color: const Color(0xFF34D399),
        ),
        const SizedBox(height: Spacing.md),
        _MacroBar(
          label: 'Kohlenhydrate',
          valueG: macros.carbs,
          goalG: macros.carbsGoal,
          color: const Color(0xFFFBBF24),
        ),
        const SizedBox(height: Spacing.md),
        _MacroBar(
          label: 'Fett',
          valueG: macros.fat,
          goalG: macros.fatGoal,
          color: const Color(0xFFF87171),
        ),
      ],
    );
  }
}

class _MacroBar extends StatelessWidget {
  const _MacroBar({
    required this.label,
    required this.valueG,
    required this.goalG,
    required this.color,
  });

  final String label;
  final double valueG;
  final int goalG;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = goalG > 0 ? (valueG / goalG).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            Text(
              '${valueG.toStringAsFixed(0)} / $goalG g',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: Spacing.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(Corners.pill),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: pct),
            duration: Motion.emphasized,
            curve: Motion.standardCurve,
            builder: (context, animatedPct, _) => LinearProgressIndicator(
              value: animatedPct,
              minHeight: 8,
              backgroundColor: AppColors.surfaceElevated,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

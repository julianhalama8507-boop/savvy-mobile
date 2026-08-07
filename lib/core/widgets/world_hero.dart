import 'package:flutter/material.dart';

import '../design/animation_system.dart';
import '../design/spacing.dart';
import '../design/typography.dart';
import '../design/world_palette.dart';
import '../theme/app_colors.dart';

/// SPEC-010 · Hero Sections (Objective 6).
///
/// One reusable hero component, themed per world through [world]. It is the
/// visual anchor at the top of a world: a large metric, a supporting line and
/// the world's signature accent as a soft wash and glow. Kitchen (Fridge
/// Hero), Shopping (Shopping Focus Hero) and Finance (Budget Hero) all render
/// this exact widget, so the worlds differ by accent and content, never by
/// structure.
class WorldHero extends StatelessWidget {
  const WorldHero({
    super.key,
    required this.world,
    required this.eyebrow,
    required this.metric,
    required this.caption,
    this.icon,
    this.metricColor,
    this.trailing,
    this.child,
  });

  final SavvyWorld world;

  /// Small uppercase label above the metric (e.g. \"KÜHLSCHRANK\").
  final String eyebrow;

  /// The headline value (e.g. \"128,40 €\").
  final String metric;

  /// Supporting line under the metric.
  final String caption;

  /// Optional leading glyph shown in an accent chip.
  final IconData? icon;

  /// Optional override for the metric colour (e.g. red when overspent);
  /// defaults to primary text.
  final Color? metricColor;

  /// Optional trailing widget aligned to the eyebrow row (e.g. a status pill).
  final Widget? trailing;

  /// Optional content appended below the metric (e.g. a progress bar).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = world.accent;

    return AppearFadeSlide(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: Corners.heroRadius,
          border: Border.all(color: accent.withValues(alpha: 0.30)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: 0.18),
              AppColors.surface,
            ],
          ),
          boxShadow: Elevations.glow(accent),
        ),
        padding: Spacing.heroPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(Corners.sm),
                      border: Border.all(color: accent.withValues(alpha: 0.45)),
                    ),
                    child: Icon(icon, size: 18, color: accent),
                  ),
                  const SizedBox(width: Spacing.md),
                ],
                Expanded(
                  child: Text(
                    eyebrow.toUpperCase(),
                    style: AppTypography.eyebrow(accent),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: Spacing.md),
            Text(
              metric,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 30,
                color: metricColor ?? AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              caption,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
            ),
            if (child != null) ...[
              const SizedBox(height: Spacing.lg),
              child!,
            ],
          ],
        ),
      ),
    );
  }
}

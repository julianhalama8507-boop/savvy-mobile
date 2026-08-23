import 'package:flutter/material.dart';

import '../design/animation_system.dart';
import '../design/spacing.dart';
import '../theme/app_colors.dart';

/// SPEC-010 · Adaptive Layout System (Objective 11).
///
/// Savvy must feel native on phones, large phones, foldables and Android
/// tablets. The rule of thumb: content lists should stop stretching to the
/// full width of a wide screen. These helpers turn an available width into a
/// sensible column count and provide reusable grid + card widgets so no screen
/// hand-rolls (or duplicates) its own responsive layout.
abstract final class Breakpoints {
  const Breakpoints._();

  /// Material 3 window-size thresholds.
  static const double medium = 600; // large phones / small foldables
  static const double expanded = 840; // tablets / unfolded foldables

  /// Column count for item grids at a given available width.
  ///
  /// * compact phones stay single-column (preserving the familiar full-width,
  ///   swipe-enabled rows — no regression),
  /// * large phones / foldables get 2 columns,
  /// * tablets — and any wider surface — cap at 3 columns (Review-003: the
  ///   grid must never stretch to 4 cards per row, even on very wide
  ///   tablets/desktops; 3 stays the ceiling everywhere).
  static int itemColumns(double width) {
    if (width >= expanded) return 3;
    if (width >= medium) return 2;
    return 1;
  }
}

/// A lightweight, profile-friendly grid.
///
/// It lays [children] out in equal-width columns using a plain `Column` of
/// `Row`s — no nested scrollables and no intrinsic-dimension passes — so it
/// drops straight into an existing `ListView` without the layout cost of a
/// shrink-wrapped `GridView`. The trailing cells of the last row are filled
/// with spacers so every card keeps a consistent width.
class AdaptiveItemGrid extends StatelessWidget {
  const AdaptiveItemGrid({
    super.key,
    required this.columns,
    required this.children,
    this.spacing = Spacing.md,
  });

  final int columns;
  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    if (columns <= 1) {
      // Single column: a plain vertical stack keeps callers simple.
      return Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1) SizedBox(height: spacing),
          ],
        ],
      );
    }

    final rows = <Widget>[];
    for (var start = 0; start < children.length; start += columns) {
      final rowChildren = <Widget>[];
      for (var col = 0; col < columns; col++) {
        final index = start + col;
        if (col > 0) rowChildren.add(SizedBox(width: spacing));
        rowChildren.add(
          Expanded(
            child: index < children.length
                ? children[index]
                : const SizedBox.shrink(),
          ),
        );
      }
      // Top-aligned rows keep equal-width cards without an IntrinsicHeight
      // pass — cheaper (Objective 8) and safe for cards that contain a Wrap,
      // which does not support intrinsic-dimension queries.
      rows.add(
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: rowChildren),
      );
      if (start + columns < children.length) {
        rows.add(SizedBox(height: spacing));
      }
    }
    return Column(children: rows);
  }
}

/// The shared visual shell for a responsive item card (inventory / shopping).
///
/// A single card design — icon, title, quantity line, optional badge and an
/// optional trailing/action strip — reused by every world so the grid reads
/// as one system. It carries the app's press feedback and rounded, hairline
/// surface styling; callers supply only content and behaviour.
class ResponsiveItemCard extends StatelessWidget {
  const ResponsiveItemCard({
    super.key,
    required this.icon,
    required this.title,
    required this.quantity,
    this.quantitySecondary,
    this.badge,
    this.trailing,
    this.actions,
    this.accent = AppColors.primaryAccent,
    this.dimmed = false,
    this.borderColor,
    this.onTap,
    this.onLongPress,
  });

  /// Leading emoji glyph (items carry an emoji `icon`).
  final String icon;
  final String title;

  /// e.g. \"2 Stk\" — the quantity line.
  final String quantity;

  /// Optional second, compact quantity line (e.g. a package-rounding note).
  /// Omitted entirely — no extra height — when null.
  final String? quantitySecondary;

  /// Optional status pill (e.g. an expiry badge).
  final Widget? badge;

  /// Optional trailing widget shown on the title row (e.g. price).
  final Widget? trailing;

  /// Optional action strip pinned to the bottom of the card.
  final Widget? actions;

  final Color accent;

  /// Muted styling for completed / checked items.
  final bool dimmed;

  final Color? borderColor;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PressableScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: Corners.cardRadius,
          border: Border.all(color: borderColor ?? AppColors.border),
        ),
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(Corners.sm),
                  ),
                  child: Text(icon, style: const TextStyle(fontSize: 20)),
                ),
                const SizedBox(width: Spacing.sm),
                if (trailing != null) Flexible(child: trailing!),
              ],
            ),
            const SizedBox(height: Spacing.md),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: dimmed ? AppColors.textMuted : AppColors.textPrimary,
                decoration: dimmed ? TextDecoration.lineThrough : null,
              ),
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              quantity,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
            if (quantitySecondary != null) ...[
              const SizedBox(height: Spacing.xxs),
              Text(
                quantitySecondary!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ],
            if (badge != null) ...[
              const SizedBox(height: Spacing.sm),
              badge!,
            ],
            if (actions != null) ...[
              const SizedBox(height: Spacing.md),
              actions!,
            ],
          ],
        ),
      ),
    );
  }
}

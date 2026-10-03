import 'package:flutter/material.dart';

import '../design/motion.dart';
import '../theme/app_colors.dart';

/// How strongly a [WorldSurfaceCard] reads against its neighbours.
enum WorldSurfaceEmphasis {
  /// Supporting intelligence: neutral border, barely any accent.
  quiet,

  /// A primary card of the world: restrained accent wash + accent border.
  primary,
}

/// Phase 6 · the one premium surface used across the three root worlds.
///
/// `AppColors.surface` with a subtle border, a restrained world-accent wash
/// and a soft shadow — no blur, no glass. [selected] strengthens the accent
/// (and callers must still show a non-colour selected signal, e.g. a check).
/// State changes animate with [Motion.fast]; under reduced motion they apply
/// instantly.
class WorldSurfaceCard extends StatelessWidget {
  const WorldSurfaceCard({
    super.key,
    required this.accent,
    required this.child,
    this.emphasis = WorldSurfaceEmphasis.quiet,
    this.selected = false,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 16,
  });

  final Color accent;
  final Widget child;
  final WorldSurfaceEmphasis emphasis;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final primary = emphasis == WorldSurfaceEmphasis.primary;
    final washAlpha = selected ? 0.16 : (primary ? 0.12 : 0.03);
    final borderColor =
        selected
            ? accent.withValues(alpha: 0.75)
            : (primary ? accent.withValues(alpha: 0.35) : AppColors.border);

    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : Motion.fast,
      curve: Motion.standardCurve,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              accent.withValues(alpha: washAlpha),
              AppColors.surface,
            ),
            AppColors.surface,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

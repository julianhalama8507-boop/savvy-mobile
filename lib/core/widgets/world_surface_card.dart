import 'package:flutter/material.dart';

import '../design/motion.dart';
import '../theme/app_colors.dart';

/// How strongly a [WorldSurfaceCard] reads against its neighbours.
enum WorldSurfaceEmphasis {
  /// Supporting intelligence: neutral border, barely any accent.
  quiet,

  /// A primary card of the world: restrained accent wash + accent border.
  primary,

  /// The one large World Card of the root screen: opaque, lighter than the
  /// regular surface, a clearer accent wash/border and a soft accent halo.
  hero,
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

  /// Width of the surface border. The border is part of the card's box: the
  /// child gets `size - padding - 2 * borderWidth`. Anything that pre-computes
  /// the child's size (the fullscreen frame) must subtract it too.
  static const double borderWidth = 1;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final hero = emphasis == WorldSurfaceEmphasis.hero;
    final primary = hero || emphasis == WorldSurfaceEmphasis.primary;
    final washAlpha = selected ? 0.16 : (hero ? 0.2 : (primary ? 0.12 : 0.03));
    final borderColor =
        selected
            ? accent.withValues(alpha: 0.75)
            : (hero
                ? accent.withValues(alpha: 0.55)
                : (primary
                    ? accent.withValues(alpha: 0.35)
                    : AppColors.border));
    // The hero surface starts one tier lighter and is fully opaque, so text
    // contrast never depends on what is behind it.
    final base = hero ? AppColors.surfaceElevated : AppColors.surface;

    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : Motion.fast,
      curve: Motion.standardCurve,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor, width: borderWidth),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(accent.withValues(alpha: washAlpha), base),
            AppColors.surface,
          ],
        ),
        boxShadow: [
          if (hero)
            BoxShadow(
              color: accent.withValues(alpha: 0.22),
              blurRadius: 28,
              spreadRadius: -2,
            ),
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

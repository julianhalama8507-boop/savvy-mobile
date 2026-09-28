import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import 'polar_background.dart';

/// POL-57 Phase 3 — the branded surface [AppGate] shows while
/// `sessionControllerProvider` is genuinely still resolving at app start.
///
/// This is *not* a fake splash screen: it mounts for exactly as long as
/// session resolution actually takes and is torn down the instant
/// [AppGate] gets a real `AsyncData` — there is no artificial minimum
/// display time here or in [AppGate]. The wordmark plays a single
/// restrained fade + scale ([Motion.brandReveal]) and never loops.
///
/// Uses a lightweight [PolarBackground] variant (no aurora/tundra) so the
/// very first frame the user sees paints cheaply.
class BrandRevealSurface extends StatefulWidget {
  const BrandRevealSurface({super.key});

  @override
  State<BrandRevealSurface> createState() => _BrandRevealSurfaceState();
}

class _BrandRevealSurfaceState extends State<BrandRevealSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.brandReveal,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: Motion.emphasizedCurve,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final wordmark = Text(
      'POLAWARE',
      style: TextStyle(
        fontFamily: AppTheme.darkTheme.textTheme.headlineMedium?.fontFamily,
        color: AppColors.textPrimary,
        fontWeight: FontWeight.w800,
        fontSize: 28,
        letterSpacing: 2.4,
      ),
    );

    final content =
        reduceMotion
            ? wordmark
            : AnimatedBuilder(
              animation: _curved,
              builder:
                  (context, child) => Opacity(
                    opacity: _curved.value,
                    child: Transform.scale(
                      scale: 0.92 + 0.08 * _curved.value,
                      child: child,
                    ),
                  ),
              child: wordmark,
            );

    return Semantics(
      label: 'POLAWARE wird geladen',
      child: Stack(
        fit: StackFit.expand,
        children: [
          const PolarBackground(showAurora: false, showTundra: false),
          Center(child: content),
        ],
      ),
    );
  }
}

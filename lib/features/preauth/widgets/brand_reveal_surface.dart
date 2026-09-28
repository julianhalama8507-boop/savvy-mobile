import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import 'polar_background.dart';

/// POL-57 Phase 3/4 — the branded surface [AppGate] shows while
/// `sessionControllerProvider` is genuinely still resolving at app start.
///
/// This is *not* a fake splash screen: it mounts for exactly as long as
/// session resolution actually takes and is torn down the instant
/// [AppGate] gets a real `AsyncData` — there is no artificial minimum
/// display time here or in [AppGate]. The wordmark plays a single
/// restrained fade + scale ([Motion.brandReveal]) and never loops.
///
/// Uses [PolarWorldIntensity.minimal] (sky + stars only, no aurora/snow)
/// so the very first frame the user sees paints cheaply and reads as a
/// restrained *prelude* to Cold Open rather than competing with it.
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
    final width = MediaQuery.sizeOf(context).width;

    // POL-57 Phase 4 correction pass: `AppTypography.fontFamily` ("Inter")
    // is declared app-wide but is not bundled as an asset, so forcing it
    // here (as the previous version did) silently falls back through
    // Flutter's font resolution in a way that produced the reported
    // brand-reveal typography defects. The wordmark is deliberately built
    // with [RichText] rather than [Text]: [Text] always merges its style
    // onto the ambient `DefaultTextStyle`, which carries the app theme's
    // forced "Inter" family, so even an explicit `fontFamily: null` on a
    // [Text] would still inherit "Inter" rather than the platform's
    // native sans-serif. [RichText] performs no such merge, so
    // `fontFamily: null` here genuinely means "let the engine resolve
    // its default" — the true platform system font (San Francisco on
    // iOS) — without downloading, bundling, or referencing any font.
    final wordmark = RichText(
      textAlign: TextAlign.center,
      text: TextSpan(
        text: 'POLAWARE',
        style: TextStyle(
          fontFamily: null,
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: width < 380 ? 42 : 48,
          letterSpacing: 1.4,
          decoration: TextDecoration.none,
        ),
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
          const PolarBackground(intensity: PolarWorldIntensity.minimal),
          // Visual center sits at ~44% height (Alignment y = -0.12), slightly
          // above true center per the corrected brand-reveal composition.
          Align(alignment: const Alignment(0, -0.12), child: content),
        ],
      ),
    );
  }
}

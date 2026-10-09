import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';

/// POL-57 Phase 4 — how much of the frozen polar-world composition a given
/// [PolarBackground] paints.
///
/// The world must feel continuous across every PreAuth screen, so every
/// level shares the same layer order, colours and zone proportions —
/// [rich] and [quiet] only differ in how much of the scenic detail is
/// dialled back, per the approved "same world, different focus levels"
/// direction.
enum PolarWorldIntensity {
  /// Cold Open — the master screen. Full aurora, full snow landscape, the
  /// far-ridge tree silhouettes, and the (very subtle) living aurora
  /// drift.
  rich,

  /// Name / Account / the login-only return path. Same world, same
  /// palette, same layer order — but the horizon detail and aurora
  /// presence are dialled back so the auth card reads as the clear focal
  /// point instead of competing with the scenery.
  quiet,

  /// The brand-loading reveal. Sky + stars only — cheap to paint for the
  /// very first frame the user ever sees, with no aurora/horizon/Frost
  /// Shelf to keep it a restrained *prelude* to Cold Open, not a
  /// competing composition.
  minimal,
}

/// POL-57 Phase 4 — the frozen-art-direction "illustrated polar world"
/// backdrop shared by the brand reveal, Cold Open, Name/Account and the
/// login-only return path.
///
/// Deliberately a native-Flutter foundation (gradients + `CustomPainter`
/// shapes, one slow ambient drift) — no Rive, no photorealism, no runtime-
/// random placement, no particle engine, no video, no imported artwork.
/// Every colour comes from the named polar/aurora/frost tokens on
/// [AppColors]; nothing here hard-codes a hex value.
///
/// Layer order (back to front), matching the approved composition zones:
///  1. deep navy sky gradient (zones A–C)
///  2. sparse deterministic stars (sky only)
///  3. 2–3 soft aurora ribbons (zone B, strongest ~18–38% height)
///  4. far snow horizon + (rich only) a few simple tree silhouettes (zone C)
///  5. mid snow field (zone C→D transition)
///  6. the large Frost Shelf foreground (zone D, extending to the bottom)
class PolarBackground extends StatefulWidget {
  const PolarBackground({super.key, this.intensity = PolarWorldIntensity.rich});

  final PolarWorldIntensity intensity;

  @override
  State<PolarBackground> createState() => _PolarBackgroundState();
}

class _PolarBackgroundState extends State<PolarBackground>
    with SingleTickerProviderStateMixin {
  // A one-shot settle-in, never a loop: the aurora eases from a faint
  // initial offset into its resting position once, then stops for good.
  // Deliberately NOT `repeat()` — an infinite drift is exactly the
  // "distracting autonomous loop" the frozen motion spec rules out, and
  // it would also mean this animation could never finish, which breaks
  // `pumpAndSettle` for every screen that mounts this background.
  //
  // POL-57 Phase 5 real-device fix: this used to be a `late final` field
  // initializer (`late final AnimationController _drift = AnimationController(...)`),
  // which constructs the controller LAZILY, on first access — not
  // necessarily in `initState()`. For `minimal` intensity or reduced
  // motion, neither `didChangeDependencies` (guarded below) nor `build()`
  // (see the `animateDrift` branch) ever actually touches `_drift`, which
  // meant `dispose()` — which unconditionally calls `_drift.dispose()` —
  // was the FIRST access, triggering lazy construction of a brand-new
  // `AnimationController(vsync: this)` on a `State` that is already being
  // torn down. Creating a ticker against a deactivated `TickerProvider`
  // throws exactly the "Looking up a deactivated widget's ancestor is
  // unsafe" exception a physical Samsung Android device hit. Declaring the
  // field without an initializer and constructing it eagerly in
  // `initState()` instead guarantees `_drift` always exists, fully valid,
  // by the time `dispose()` can ever run — construction and disposal are
  // now unconditionally paired, and nothing about the one-shot drift
  // animation, `minimal` intensity, or reduced-motion behavior changes.
  late final AnimationController _drift;
  bool _driftDecided = false;

  @override
  void initState() {
    super.initState();
    _drift = AnimationController(vsync: this, duration: Motion.auroraDrift);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery isn't safely readable in initState (it isn't attached to
    // the tree yet); didChangeDependencies is the correct one-time place.
    // Guarded so this decision is made exactly once per mount, not on
    // every later dependency change.
    if (_driftDecided) return;
    _driftDecided = true;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!reduceMotion && widget.intensity != PolarWorldIntensity.minimal) {
      _drift.forward();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final intensity = widget.intensity;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animateDrift =
        !reduceMotion && intensity != PolarWorldIntensity.minimal;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.polarSkyDeep,
            AppColors.polarSkyMid,
            AppColors.polarSkyMid,
          ],
          stops: [0.0, 0.6, 1.0],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _StarfieldPainter(
                  dim: intensity == PolarWorldIntensity.quiet,
                ),
              ),
            ),
          ),
          if (intensity != PolarWorldIntensity.minimal)
            Positioned.fill(
              child: RepaintBoundary(
                child:
                    animateDrift
                        ? AnimatedBuilder(
                          animation: _drift,
                          builder:
                              (context, _) => CustomPaint(
                                painter: _AuroraPainter(
                                  quiet: intensity == PolarWorldIntensity.quiet,
                                  driftT:
                                      Curves.easeInOut.transform(_drift.value) *
                                          2 -
                                      1,
                                ),
                              ),
                        )
                        : CustomPaint(
                          painter: _AuroraPainter(
                            quiet: intensity == PolarWorldIntensity.quiet,
                            driftT: 0,
                          ),
                        ),
              ),
            ),
          if (intensity != PolarWorldIntensity.minimal)
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SnowLandscapePainter(
                    rich: intensity == PolarWorldIntensity.rich,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Sparse, deterministic stars — fixed, hand-placed fractional positions
/// within the sky band only (never below the horizon). Never `Random()` at
/// runtime, so the sky is stable across every rebuild, frame and widget
/// test.
class _StarfieldPainter extends CustomPainter {
  const _StarfieldPainter({required this.dim});

  /// `quiet` intensity dims the sky slightly so it doesn't compete with
  /// the auth card.
  final bool dim;

  // 20 stars, all within the sky region (y <= ~0.42) per the approved
  // 15–25 count.
  static const List<Offset> _positions = [
    Offset(0.08, 0.08),
    Offset(0.18, 0.19),
    Offset(0.30, 0.06),
    Offset(0.42, 0.14),
    Offset(0.55, 0.04),
    Offset(0.66, 0.17),
    Offset(0.77, 0.08),
    Offset(0.88, 0.21),
    Offset(0.15, 0.29),
    Offset(0.36, 0.25),
    Offset(0.60, 0.27),
    Offset(0.83, 0.31),
    Offset(0.25, 0.38),
    Offset(0.48, 0.36),
    Offset(0.70, 0.40),
    Offset(0.92, 0.11),
    Offset(0.05, 0.23),
    Offset(0.94, 0.34),
    Offset(0.40, 0.03),
    Offset(0.10, 0.41),
  ];

  static const List<double> _radii = [
    1.3,
    0.9,
    1.5,
    1.0,
    1.7,
    0.9,
    1.2,
    1.4,
    0.9,
    1.6,
    1.0,
    1.3,
    0.9,
    1.5,
    1.1,
    0.9,
    1.2,
    1.0,
    1.4,
    1.1,
  ];

  // A little brightness variety without a random source.
  static const List<double> _alphas = [
    0.85,
    0.45,
    0.95,
    0.55,
    1.0,
    0.45,
    0.70,
    0.85,
    0.45,
    0.90,
    0.55,
    0.75,
    0.45,
    0.90,
    0.60,
    0.45,
    0.70,
    0.55,
    0.80,
    0.60,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final baseAlpha = dim ? 0.6 : 1.0;
    for (var i = 0; i < _positions.length; i++) {
      final paint =
          Paint()
            ..color = AppColors.starColor.withValues(
              alpha: _alphas[i] * baseAlpha,
            );
      final offset = Offset(
        _positions[i].dx * size.width,
        _positions[i].dy * size.height,
      );
      canvas.drawCircle(offset, _radii[i], paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StarfieldPainter oldDelegate) =>
      oldDelegate.dim != dim;
}

/// The aurora — 2–3 broad, soft-edged ribbons (never many thin chaotic
/// lines), each a filled path between a wavy top and bottom edge, blurred
/// for an illustrative, translucent glow. Colour mix follows the approved
/// ~70% green/teal, ~20% cyan/blue, ~10% soft-violet-accent split across
/// the hero/mid/soft bands.
class _AuroraPainter extends CustomPainter {
  const _AuroraPainter({required this.quiet, required this.driftT});

  final bool quiet;

  /// -1..1 — the current point in the slow horizontal drift cycle.
  final double driftT;

  Path _ribbon(
    Size size, {
    required double xShiftFraction,
    required List<Offset> topFractions,
    required List<Offset> bottomFractions,
  }) {
    final dx = xShiftFraction * size.width;
    Offset p(Offset f) => Offset(f.dx * size.width + dx, f.dy * size.height);

    final path =
        Path()..moveTo(p(topFractions.first).dx, p(topFractions.first).dy);
    for (var i = 1; i < topFractions.length; i += 3) {
      path.cubicTo(
        p(topFractions[i]).dx,
        p(topFractions[i]).dy,
        p(topFractions[i + 1]).dx,
        p(topFractions[i + 1]).dy,
        p(topFractions[i + 2]).dx,
        p(topFractions[i + 2]).dy,
      );
    }
    for (var i = 1; i < bottomFractions.length; i += 3) {
      path.cubicTo(
        p(bottomFractions[i]).dx,
        p(bottomFractions[i]).dy,
        p(bottomFractions[i + 1]).dx,
        p(bottomFractions[i + 1]).dy,
        p(bottomFractions[i + 2]).dx,
        p(bottomFractions[i + 2]).dy,
      );
    }
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dimFactor = quiet ? 0.62 : 1.0;

    // Hero band — broad arc, upper-left toward mid-right. Mostly green.
    final hero = _ribbon(
      size,
      xShiftFraction: driftT * 0.012,
      topFractions: const [
        Offset(-0.10, 0.16),
        Offset(0.10, 0.10),
        Offset(0.32, 0.22),
        Offset(0.50, 0.19),
        Offset(0.70, 0.14),
        Offset(0.90, 0.21),
        Offset(1.10, 0.17),
      ],
      bottomFractions: const [
        Offset(1.10, 0.29),
        Offset(0.90, 0.34),
        Offset(0.68, 0.27),
        Offset(0.50, 0.31),
        Offset(0.30, 0.35),
        Offset(0.10, 0.24),
        Offset(-0.10, 0.28),
      ],
    );
    final heroPaint =
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              AppColors.auroraGreen.withValues(alpha: 0.50 * dimFactor),
              AppColors.auroraTeal.withValues(alpha: 0.42 * dimFactor),
              AppColors.auroraGreen.withValues(alpha: 0.30 * dimFactor),
            ],
          ).createShader(Offset.zero & size)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22);
    canvas.drawPath(hero, heroPaint);

    // Mid band — sits lower, teal into cyan (the ~20% cyan/blue share).
    final mid = _ribbon(
      size,
      xShiftFraction: driftT * -0.018,
      topFractions: const [
        Offset(-0.10, 0.27),
        Offset(0.14, 0.32),
        Offset(0.34, 0.26),
        Offset(0.52, 0.30),
        Offset(0.72, 0.35),
        Offset(0.92, 0.28),
        Offset(1.10, 0.33),
      ],
      bottomFractions: const [
        Offset(1.10, 0.40),
        Offset(0.92, 0.36),
        Offset(0.70, 0.42),
        Offset(0.52, 0.38),
        Offset(0.32, 0.34),
        Offset(0.14, 0.41),
        Offset(-0.10, 0.36),
      ],
    );
    final midPaint =
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.auroraTeal.withValues(alpha: 0.36 * dimFactor),
              AppColors.auroraCyan.withValues(alpha: 0.30 * dimFactor),
            ],
          ).createShader(Offset.zero & size)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 20);
    canvas.drawPath(mid, midPaint);

    // Soft band — the faint depth-only violet accent (the ~10% share).
    // Skipped entirely at `quiet` — the scenery calms down, the identity
    // (green/teal + stars) stays.
    if (!quiet) {
      final soft = _ribbon(
        size,
        xShiftFraction: driftT * 0.01,
        topFractions: const [
          Offset(-0.10, 0.34),
          Offset(0.16, 0.38),
          Offset(0.38, 0.33),
          Offset(0.56, 0.37),
          Offset(0.76, 0.41),
          Offset(0.94, 0.35),
          Offset(1.10, 0.39),
        ],
        bottomFractions: const [
          Offset(1.10, 0.44),
          Offset(0.94, 0.41),
          Offset(0.74, 0.46),
          Offset(0.56, 0.43),
          Offset(0.36, 0.40),
          Offset(0.16, 0.45),
          Offset(-0.10, 0.42),
        ],
      );
      final softPaint =
          Paint()
            ..color = AppColors.auroraVioletAccent.withValues(alpha: 0.16)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24);
      canvas.drawPath(soft, softPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter oldDelegate) =>
      oldDelegate.quiet != quiet || oldDelegate.driftT != driftT;
}

/// The snow landscape: a far ridge (with, at `rich`, a few extremely
/// simple tree silhouettes for depth), a mid snow field, and the large
/// foreground Frost Shelf the CTAs sit against. The Frost Shelf carries a
/// gentle rise on the left (behind which the future character will later
/// emerge — center-left, never rendered yet) and fills solid down to the
/// bottom of the screen.
class _SnowLandscapePainter extends CustomPainter {
  const _SnowLandscapePainter({required this.rich});

  final bool rich;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Zone C — far horizon ridge (~0.45–0.62).
    final farRidge =
        Path()
          ..moveTo(0, h * 0.58)
          ..cubicTo(w * 0.18, h * 0.50, w * 0.36, h * 0.60, w * 0.55, h * 0.52)
          ..cubicTo(w * 0.74, h * 0.46, w * 0.90, h * 0.56, w, h * 0.50)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      farRidge,
      Paint()..color = AppColors.frostFar.withValues(alpha: 0.55),
    );

    if (rich) {
      // A handful of extremely simple triangular tree silhouettes,
      // deterministic, sparse — depth only, never detailed.
      final treePaint =
          Paint()..color = AppColors.frostFar.withValues(alpha: 0.5);
      const treeXFractions = [0.22, 0.28, 0.68, 0.74, 0.80];
      const treeBaseYFractions = [0.565, 0.575, 0.545, 0.555, 0.565];
      const treeHeights = [0.028, 0.022, 0.026, 0.020, 0.024];
      for (var i = 0; i < treeXFractions.length; i++) {
        final baseX = treeXFractions[i] * w;
        final baseY = treeBaseYFractions[i] * h;
        final treeH = treeHeights[i] * h;
        final treeW = treeH * 0.7;
        final tree =
            Path()
              ..moveTo(baseX, baseY - treeH)
              ..lineTo(baseX - treeW / 2, baseY)
              ..lineTo(baseX + treeW / 2, baseY)
              ..close();
        canvas.drawPath(tree, treePaint);
      }
    }

    // Zone C→D — mid snow field, bridges the horizon into the Frost Shelf.
    final midField =
        Path()
          ..moveTo(0, h * 0.63)
          ..cubicTo(w * 0.24, h * 0.56, w * 0.40, h * 0.66, w * 0.60, h * 0.60)
          ..cubicTo(w * 0.80, h * 0.55, w * 0.92, h * 0.63, w, h * 0.58)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      midField,
      Paint()..color = AppColors.frostMid.withValues(alpha: 0.22),
    );

    // Zone D — the Frost Shelf: a single broad foreground form, slightly
    // higher on the left (a soft mound around x≈0.32–0.42 — the reserved
    // center-left character stage), a gentle dip, and a soft rise back up
    // on the right. Fills solid to the bottom (zone E sits on this).
    final shelf =
        Path()
          ..moveTo(0, h * 0.70)
          ..cubicTo(w * 0.14, h * 0.64, w * 0.24, h * 0.63, w * 0.34, h * 0.635)
          ..cubicTo(w * 0.40, h * 0.638, w * 0.44, h * 0.66, w * 0.52, h * 0.70)
          ..cubicTo(w * 0.62, h * 0.745, w * 0.74, h * 0.70, w * 0.86, h * 0.68)
          ..cubicTo(w * 0.93, h * 0.67, w * 0.97, h * 0.675, w, h * 0.685)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();

    final shelfPaint =
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppColors.frostShadow.withValues(alpha: 0.18),
              AppColors.frostForeground,
            ],
            stops: const [0.0, 0.16],
          ).createShader(Rect.fromLTWH(0, h * 0.60, w, h * 0.40));
    canvas.drawPath(shelf, shelfPaint);
  }

  @override
  bool shouldRepaint(covariant _SnowLandscapePainter oldDelegate) =>
      oldDelegate.rich != rich;
}

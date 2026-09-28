import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// POL-57 Phase 3 — the restrained, deterministic "illustrated polar world"
/// backdrop shared by the brand reveal, Cold Open and Name/Account steps.
///
/// Deliberately a native-Flutter foundation (gradients, `CustomPainter`,
/// simple opacity/blur layers) that Phase 4 can refine — no Rive, no
/// photorealism, no runtime-random star placement, no particle engine, no
/// video. Every colour it paints with comes from the named polar/aurora
/// tokens on [AppColors]; nothing here hard-codes a hex value.
class PolarBackground extends StatelessWidget {
  const PolarBackground({
    super.key,
    this.showAurora = true,
    this.showStars = true,
    this.showTundra = true,
  });

  /// Set false for a lighter-weight variant (see `BrandRevealSurface`,
  /// which wants a cheap, fast-painting backdrop rather than the full
  /// composition).
  final bool showAurora;
  final bool showStars;
  final bool showTundra;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.polarDusk, AppColors.polarNight],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showStars)
            const Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _StarfieldPainter()),
              ),
            ),
          if (showAurora) const _AuroraGlow(),
          if (showTundra)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _TundraSilhouette(),
            ),
        ],
      ),
    );
  }
}

/// One restrained aurora presence — a single soft, blurred teal-to-violet
/// band near the top of the screen. Not a shader, not an animation: a
/// blurred gradient shape, cheap to paint and easy for Phase 4 to replace.
class _AuroraGlow extends StatelessWidget {
  const _AuroraGlow();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: -60,
      left: -30,
      right: -30,
      height: 240,
      child: IgnorePointer(
        child: RepaintBoundary(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 50, sigmaY: 36),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(240)),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.auroraTeal.withValues(alpha: 0.30),
                    AppColors.auroraVioletSoft.withValues(alpha: 0.22),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sparse, deterministic stars — fixed, hand-placed fractional positions.
/// Never `Random()` at runtime, so the sky is stable across every rebuild
/// and frame (and reproducible in widget tests/screenshots).
class _StarfieldPainter extends CustomPainter {
  const _StarfieldPainter();

  static const List<Offset> _positions = [
    Offset(0.08, 0.10),
    Offset(0.18, 0.22),
    Offset(0.30, 0.07),
    Offset(0.42, 0.16),
    Offset(0.55, 0.05),
    Offset(0.66, 0.19),
    Offset(0.77, 0.09),
    Offset(0.88, 0.24),
    Offset(0.15, 0.32),
    Offset(0.36, 0.28),
    Offset(0.60, 0.30),
    Offset(0.83, 0.34),
    Offset(0.25, 0.42),
    Offset(0.48, 0.40),
    Offset(0.70, 0.44),
    Offset(0.92, 0.12),
    Offset(0.05, 0.26),
    Offset(0.94, 0.38),
  ];

  static const List<double> _radii = [
    1.4,
    1.0,
    1.6,
    1.1,
    1.8,
    1.0,
    1.3,
    1.5,
    1.0,
    1.7,
    1.1,
    1.4,
    1.0,
    1.6,
    1.2,
    1.0,
    1.3,
    1.1,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = AppColors.white.withValues(alpha: 0.55);
    for (var i = 0; i < _positions.length; i++) {
      final offset = Offset(
        _positions[i].dx * size.width,
        _positions[i].dy * size.height,
      );
      canvas.drawCircle(offset, _radii[i], paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StarfieldPainter oldDelegate) => false;
}

/// A simple two-tier cartoon snow horizon: a dimmer far tundra ridge and a
/// brighter near "Frost Shelf" foreground edge. Deliberately simple bezier
/// silhouettes, not final Phase-4 geometry.
class _TundraSilhouette extends StatelessWidget {
  const _TundraSilhouette();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 150,
      width: double.infinity,
      child: RepaintBoundary(child: CustomPaint(painter: _TundraPainter())),
    );
  }
}

class _TundraPainter extends CustomPainter {
  const _TundraPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final farPath =
        Path()
          ..moveTo(0, h * 0.55)
          ..cubicTo(w * 0.2, h * 0.35, w * 0.4, h * 0.62, w * 0.62, h * 0.42)
          ..cubicTo(w * 0.8, h * 0.28, w * 0.92, h * 0.5, w, h * 0.4)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      farPath,
      Paint()..color = AppColors.polarDusk.withValues(alpha: 0.55),
    );

    final nearPath =
        Path()
          ..moveTo(0, h * 0.78)
          ..cubicTo(w * 0.22, h * 0.6, w * 0.38, h * 0.86, w * 0.58, h * 0.7)
          ..cubicTo(w * 0.78, h * 0.55, w * 0.9, h * 0.82, w, h * 0.68)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      nearPath,
      Paint()..color = AppColors.white.withValues(alpha: 0.12),
    );
  }

  @override
  bool shouldRepaint(covariant _TundraPainter oldDelegate) => false;
}

import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';

/// POL-57 Phase 4 — the Cold Open, the master screen that sets the whole
/// pre-auth visual tone.
///
/// No auth call, no permissions, no questionnaire, no pricing, no
/// social-login buttons, no character selection, no fake recommendation —
/// exactly the headline and two CTAs the CTO approved. Positioned per the
/// frozen composition zones (fractions of the available height, computed
/// once per layout via [LayoutBuilder]):
///  * headline bottom-anchored inside a bounded dark-sky region that ends a
///    fixed safety gap above the Frost Shelf's highest point (~63.5%
///    height) — see the correction-pass comment in [build] for why,
///  * the CTA column starting around 84% height (zone E),
///  * the space above the headline is deliberately left to
///    `PolarBackground` — including the reserved, unrendered center-left
///    "future character" stage against the Frost Shelf.
class ColdOpenView extends StatelessWidget {
  const ColdOpenView({
    super.key,
    required this.onPrimary,
    required this.onSecondary,
  });

  /// "Ja. Legen wir los." -> moves to the Name step.
  final VoidCallback onPrimary;

  /// "Ich habe schon ein Konto" -> moves to the login-only return path.
  final VoidCallback onSecondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final w = constraints.maxWidth;

        // POL-57 Phase 4 correction pass: the headline used to sit at a
        // fixed `top: h * 0.56`, which let a wrapped 2–3 line headline
        // (compact width, or text scale 1.35) grow *downward* onto the
        // bright Frost Shelf (its highest point, the reserved-character
        // mound in `_SnowLandscapePainter.shelf`, peaks at ~63.5% height).
        // Instead of another fragile fixed `top`, the headline now lives
        // in a bounded dark-sky region whose bottom edge is pinned a fixed
        // safety gap above that shelf peak, and is bottom-anchored within
        // that region so it only ever grows upward (into ample empty sky)
        // as it wraps — the safety gap holds on every viewport and at any
        // text scale by construction, not by tuning a single number.
        const frostShelfPeakFraction = 0.635;
        const safetyGapPx = 30.0;
        final headlineRegionTop = h * 0.30;
        final headlineRegionBottom = h * frostShelfPeakFraction - safetyGapPx;
        final headlineRegionHeight = (headlineRegionBottom - headlineRegionTop)
            .clamp(80.0, double.infinity);

        return Stack(
          children: [
            // Headline — bounded dark-sky region, bottom-anchored (see
            // above); left as a Stack/Positioned child (not a Column) so a
            // very short viewport or large text scale never throws a
            // RenderFlex overflow — Stack quietly clips instead.
            Positioned(
              top: headlineRegionTop,
              left: 0,
              right: 0,
              height: headlineRegionHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.xxl),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Bereit, weniger selbst überlegen zu müssen?',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        height: 1.18,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // CTA zone — starts ~84% height.
            Positioned(
              top: h * 0.84,
              left: 0,
              right: 0,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.xxl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: SizedBox(
                        width: w * 0.82,
                        height: 58,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.frostButtonFill,
                            foregroundColor: AppColors.frostButtonText,
                            elevation: 6,
                            shadowColor: AppColors.frostShadow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            textStyle: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          onPressed: onPrimary,
                          child: const Text('Ja. Legen wir los.'),
                        ),
                      ),
                    ),
                    const SizedBox(height: Spacing.sm),
                    TextButton(
                      // The CTA zone sits on the light snow ground
                      // ([AppColors.frostForeground]); this text must be
                      // dark to be readable — it used to be drawn in that
                      // same ground colour, i.e. invisible.
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.frostShadow,
                      ),
                      onPressed: onSecondary,
                      child: const Text('Ich habe schon ein Konto'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

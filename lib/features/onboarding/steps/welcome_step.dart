import 'package:flutter/material.dart';

import '../../../core/design/animation_system.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';

/// SPEC-011B Phase 3 — the first-contact cover screen.
///
/// Pure presentation: collects nothing, submits nothing. Its only job is a
/// restrained, staged entrance (mark → title → value proposition; the CTA
/// itself lives in the shared bottom bar, appearing as the step settles)
/// using the existing [AppearFadeSlide] primitive — no new animation
/// framework, no Lottie/Rive.
class WelcomeStep extends StatelessWidget {
  const WelcomeStep({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppearFadeSlide(
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                ),
                alignment: Alignment.center,
                child: const Text('S',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    )),
              ),
            ),
            const SizedBox(height: 28),
            AppearFadeSlide(
              delay: const Duration(milliseconds: 120),
              child: Text(
                'Hi. Willkommen bei POLAWARE.',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium,
              ),
            ),
            const SizedBox(height: 14),
            AppearFadeSlide(
              delay: const Duration(milliseconds: 240),
              child: Text(
                'POLAWARE verbindet Ernährung, Küche, Einkauf und Budget zu '
                'einem System — damit Alltagsentscheidungen sich von '
                'selbst treffen.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

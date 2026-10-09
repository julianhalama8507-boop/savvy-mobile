import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';

/// POL-57 Phase 4 — the shared "same card shell language" surface for
/// every form-carrying PreAuth stage: [AuthCardShell] (Name/Account) and
/// the login-only return path both wrap their content in this, so the
/// card reads as one consistent object across the whole flow.
///
/// A solid, navy-tinted card ([AppColors.polarCard]) rather than a
/// translucent/glassmorphic one on purpose: the frozen art direction asks
/// for "controlled translucency only if it preserves readability... do
/// not overdo blur or glassmorphism... contrast must remain strong" — a
/// busy aurora/snow background sitting directly behind body text and form
/// fields is exactly the case where translucency risks that contrast, so
/// the card stays a deliberately opaque, merely *tinted* surface instead.
///
/// Also carries a local `InputDecorationTheme` override (frosted-glass
/// input fill, a border that reads against [AppColors.polarCard], a
/// calibration-glow focus ring) — scoped to this subtree only, so the
/// app's global `AppTheme` is untouched.
class PolarAuthCard extends StatelessWidget {
  const PolarAuthCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);

    // Keyboard handling lives HERE, not in the host Scaffold: every host
    // (PreAuthScreen, LoginScreen, PremiumOnboardingScaffold) sets
    // `resizeToAvoidBottomInset: false` so the Polar world background is
    // never resized when the software keyboard opens — a resized body is
    // what exposed the bare page background ("black void") on real iOS
    // Safari. Instead this scroll view pads its own bottom by the
    // keyboard inset, so the focused field scrolls into view and the CTA
    // stays reachable above the keyboard.
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Never negative, even with an extreme inset on a short viewport.
        final minContentHeight = math.max(
          0.0,
          constraints.maxHeight - Spacing.xxl * 2 - keyboardInset,
        );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            Spacing.xl,
            Spacing.xxl,
            Spacing.xl,
            Spacing.xxl + keyboardInset,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minContentHeight),
            // POL-57 Phase 4 correction pass: a plain `Center` read as
            // sitting slightly too low across Name/Account/Login, with
            // more dead space above the card than felt intentional. This
            // extra bottom-only padding biases the effective center point
            // ~26px upward (half the added padding) — a small, fixed,
            // predictable shift shared by every screen that uses this
            // card, rather than a per-screen tweak — without switching to
            // a hard top-anchor, which would overcorrect and remove the
            // "centered" feel entirely.
            child: Padding(
              padding: const EdgeInsets.only(bottom: 52),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Container(
                    padding: const EdgeInsets.all(Spacing.xxl),
                    decoration: BoxDecoration(
                      color: AppColors.polarCard,
                      borderRadius: Corners.heroRadius,
                      border: Border.all(color: AppColors.polarCardBorder),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.frostShadow.withValues(alpha: 0.35),
                          blurRadius: 28,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Theme(
                      data: baseTheme.copyWith(
                        inputDecorationTheme: baseTheme.inputDecorationTheme
                            .copyWith(
                              filled: true,
                              fillColor: AppColors.white.withValues(
                                alpha: 0.06,
                              ),
                              hintStyle: const TextStyle(
                                color: AppColors.textMuted,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(Corners.md),
                                borderSide: const BorderSide(
                                  color: AppColors.polarCardBorder,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(Corners.md),
                                borderSide: const BorderSide(
                                  color: AppColors.polarCardBorder,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(Corners.md),
                                borderSide: const BorderSide(
                                  color: AppColors.calibrationGlow,
                                  width: 1.5,
                                ),
                              ),
                            ),
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

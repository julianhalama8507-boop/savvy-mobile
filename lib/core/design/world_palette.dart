import 'package:flutter/material.dart';

import '../../app/navigation.dart';
import '../theme/app_colors.dart';

/// SPEC-010 · World Identity System (Objective 2 + 9).
///
/// Savvy is one dark application made of three root worlds (Dashboard,
/// Shopping, Finance) plus the nested Nutrition and Kitchen identities.
/// The neutral foundation is shared by every world (a Very-Dark-Black →
/// Dark-Gray → Gray ramp, owned by [AppColors]); each world then layers on
/// exactly **one** signature accent:
///
/// * Dashboard / Meals — Green (root)
/// * Shopping — Yellow (root)
/// * Finance — Red (root)
/// * Nutrition — Green, Kitchen — Blue (nested screens, not pager pages)
///
/// Brand purple is a token ([AppColors.purple]), not a root-world identity.
///
/// Nothing in the app should hard-code an accent hex value: worlds pull their
/// colour from here, and cross-world transitions interpolate between these
/// accents so the whole shell feels like a single physical object.
enum SavvyWorld {
  dashboard(
    label: 'Dashboard',
    accent: AppColors.green, // Dashboard / Meals
  ),
  nutrition(
    label: 'Ernährung',
    accent: Color(0xFF34D399), // Green
  ),
  kitchen(
    label: 'Küche',
    accent: Color(0xFF3B82F6), // Blue
  ),
  shopping(
    label: 'Einkauf',
    accent: AppColors.yellow,
  ),
  finance(
    label: 'Finanzen',
    accent: AppColors.red,
  );

  const SavvyWorld({required this.label, required this.accent});

  /// The world's single signature accent colour.
  final Color accent;

  /// Human-readable world name.
  final String label;

  /// The worlds that make up the horizontal swipe pager, in page order.
  ///
  /// SPEC-011B Phase 1: Nutrition is promoted from a Dashboard-only hero
  /// section to a real page, between Dashboard and Kitchen. It already had
  /// its own accent (green) reserved here in anticipation of this move.
  static const List<SavvyWorld> pager = [
    SavvyWorld.dashboard,
    SavvyWorld.shopping,
    SavvyWorld.finance,
  ];

  /// Maps a navigation tab to its world.
  static SavvyWorld forTab(SavvyTab tab) => switch (tab) {
        SavvyTab.dashboard => SavvyWorld.dashboard,
        SavvyTab.shopping => SavvyWorld.shopping,
        SavvyTab.finance => SavvyWorld.finance,
      };

  /// A softer, tonal variant of the accent for washes and fills.
  Color accentSoft(double alpha) => accent.withValues(alpha: alpha);

  /// The world's ambient background: the shared near-black base with a soft
  /// accent glow bleeding from the top. Every world screen sits on top of an
  /// interpolation of these gradients (see [SavvyWorldPalette.backgroundFor]).
  Gradient get backgroundGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.alphaBlend(accent.withValues(alpha: 0.16), AppColors.background),
          AppColors.background,
          AppColors.background,
        ],
        stops: const [0.0, 0.42, 1.0],
      );
}

/// Continuous, page-offset-aware helpers for the swipe shell.
///
/// The pager reports a fractional page position (e.g. 1.4 = 40 % of the way
/// from Kitchen to Shopping). These helpers turn that into a smoothly
/// interpolated accent and background so background, accent and navigation all
/// move together during a swipe — never a hard switch.
abstract final class SavvyWorldPalette {
  const SavvyWorldPalette._();

  /// The accent colour at a fractional pager position.
  static Color accentForPage(double page) {
    final worlds = SavvyWorld.pager;
    final maxIndex = worlds.length - 1;
    final clamped = page.clamp(0.0, maxIndex.toDouble());
    final lower = clamped.floor();
    final upper = (lower + 1).clamp(0, maxIndex);
    final t = clamped - lower;
    return Color.lerp(worlds[lower].accent, worlds[upper].accent, t)!;
  }

  /// The interpolated top-of-screen accent wash for the background layer.
  static Color washForPage(double page, {double alpha = 0.16}) =>
      accentForPage(page).withValues(alpha: alpha);
}

import 'package:flutter/widgets.dart';

/// SPEC-010 · Unified spacing scale (Objective 5 + 9).
///
/// A single 4-based rhythm for every gap, inset and page margin in the app.
/// Screens reference these instead of ad-hoc pixel values so padding and
/// spacing stay consistent across worlds.
abstract final class Spacing {
  const Spacing._();

  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// The horizontal margin every world screen uses for its scroll content.
  static const double pageGutter = xl;

  /// Standard inset for a card's inner content.
  static const EdgeInsets cardPadding = EdgeInsets.all(lg);

  /// Standard inset for a hero's inner content (a touch more generous).
  static const EdgeInsets heroPadding = EdgeInsets.all(xl);
}

/// SPEC-010 · Unified corner radius scale (Objective 5 + 9).
///
/// One rounding language: small controls, cards and heroes all round from the
/// same ramp so nothing looks hand-tuned.
abstract final class Corners {
  const Corners._();

  static const double xs = 8;
  static const double sm = 12;
  static const double md = 14;

  /// The signature card radius (matches the historical 18 px card corner).
  static const double lg = 18;
  static const double xl = 22;

  /// Fully pill / circular.
  static const double pill = 999;

  static const BorderRadius cardRadius = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius heroRadius = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius pillRadius =
      BorderRadius.all(Radius.circular(pill));
}

/// SPEC-010 · Unified elevation / shadow language (Objective 5 + 9).
///
/// Surfaces in Savvy are flat with a hairline border; depth is expressed with
/// soft, low-contrast shadows and accent glows rather than hard drop shadows.
abstract final class Elevations {
  const Elevations._();

  /// A soft ambient lift for floating things (FABs, raised cards).
  static List<BoxShadow> soft(Color tint) => [
        BoxShadow(
          color: tint.withValues(alpha: 0.28),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ];

  /// A wider, fainter accent glow used behind heroes.
  static List<BoxShadow> glow(Color tint) => [
        BoxShadow(
          color: tint.withValues(alpha: 0.20),
          blurRadius: 34,
          spreadRadius: -6,
          offset: const Offset(0, 10),
        ),
      ];
}

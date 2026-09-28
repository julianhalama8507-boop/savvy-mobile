import 'package:flutter/animation.dart';

/// SPEC-010 · Premium Motion System (Objective 4 + 9).
///
/// One movement language for the whole app. No screen invents its own
/// durations or curves — every transition, micro-interaction and hero
/// animation pulls its timing from here, so the app moves as a single,
/// coherent object.
///
/// The scale is deliberately short: SPEC-010 asks micro-interactions to stay
/// below ~300 ms, so [fast]/[standard]/[emphasized] all live under that
/// ceiling and only the deliberate cross-world [world] transition is longer.
abstract final class Motion {
  const Motion._();

  // ── Durations ────────────────────────────────────────────────────────────

  /// Immediate state confirmations (checkbox pop, tap scale settle).
  static const Duration instant = Duration(milliseconds: 120);

  /// Small UI reactions — chevrons, highlights, badges.
  static const Duration fast = Duration(milliseconds: 180);

  /// The default for most implicit animations (fades, slides, size).
  static const Duration standard = Duration(milliseconds: 240);

  /// Expressive one-shot moments — hero reveals, completion fade + slide.
  static const Duration emphasized = Duration(milliseconds: 300);

  /// The deliberate cross-world swipe/tap transition. Longer on purpose so
  /// the interpolation of background, accent and navigation reads as physical
  /// rather than as a cut.
  static const Duration world = Duration(milliseconds: 420);

  /// POL-57 Phase 3 — the one-time POLAWARE wordmark fade + scale shown
  /// while the session resolves at app start. The sole deliberate exception
  /// above [world]: it plays once per cold start, never loops, and is never
  /// held artificially past real session-resolution time (see
  /// `BrandRevealSurface` / `AppGate`).
  static const Duration brandReveal = Duration(milliseconds: 700);

  /// POL-57 Phase 4 — one full cycle of the PreAuth aurora's barely-visible
  /// horizontal drift (`PolarBackground`). Intentionally slow and
  /// continuous rather than a one-shot transition — the "minimal living
  /// background" the frozen art direction allows, never a distracting
  /// loop. Always skipped under reduced motion.
  static const Duration auroraDrift = Duration(seconds: 9);

  // ── Curves ───────────────────────────────────────────────────────────────

  /// The house easing — decelerate into place. Used almost everywhere.
  static const Curve standardCurve = Curves.easeOutCubic;

  /// Emphasized decelerate for hero and world-level motion (fast out, soft
  /// landing) — the Apple-Wallet / Linear feel.
  static const Cubic emphasizedCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Symmetric ease for reversible things (expand/collapse both ways).
  static const Curve reversibleCurve = Curves.easeInOutCubic;

  /// A gentle spring-like overshoot for confirmations (checkbox, completion).
  static const Curve pop = Curves.easeOutBack;
}

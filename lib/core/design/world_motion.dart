import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Phase 6 · pure geometry for the root-shell depth treatment.
///
/// Everything here is a plain function of the PageController's fractional
/// page position, so it can be unit-tested without a widget tree and used from
/// `AnimatedBuilder`s that never rebuild page content.
abstract final class WorldMotion {
  const WorldMotion._();

  /// Scale of a page that is a full page away from the live position. Very
  /// subtle on purpose (≈ 1.2 % smaller): depth, not floating cards.
  static const double adjacentScale = 0.988;

  /// Counter-parallax of a page that is a full page away (logical px).
  static const double maxParallaxShift = 10;

  /// 0 when [index] is the live page, 1 when a full page (or more) away.
  static double distance(double page, int index) =>
      math.min((page - index).abs(), 1.0);

  /// Exactly 1.0 for the settled page, [adjacentScale] a page away.
  static double depthScale(double page, int index) =>
      1.0 - (1.0 - adjacentScale) * distance(page, index);

  /// Horizontal counter-parallax: a page leaving to the left lags slightly to
  /// the right (and vice versa). 0 for the settled page, bounded by
  /// [maxParallaxShift].
  static double depthShift(double page, int index) =>
      (page - index).clamp(-1.0, 1.0) * maxParallaxShift;

  /// Identity for the settled page; otherwise a small shift + uniform scale.
  /// Apply with `Transform(alignment: Alignment.center)`. No perspective, no
  /// rotation.
  static Matrix4 depthTransform(double page, int index) {
    final scale = depthScale(page, index);
    final shift = depthShift(page, index);
    if (scale == 1.0 && shift == 0.0) return Matrix4.identity();
    return Matrix4.translationValues(shift, 0, 0) *
        Matrix4.diagonal3Values(scale, scale, 1);
  }

  /// Horizontal alignment (-1..1) of the primary world glow: it drifts gently
  /// from left to right across the pager.
  static double glowAlignmentX(
    double page,
    int pageCount, {
    double span = 0.5,
  }) {
    if (pageCount <= 1) return 0;
    final t = (page / (pageCount - 1)).clamp(0.0, 1.0);
    return (t * 2 - 1) * span;
  }

  /// Centre x (in px) of the moving navigation indicator for [page].
  static double navIndicatorCenter(double page, int pageCount, double width) {
    final clamped = page.clamp(0.0, (pageCount - 1).toDouble());
    return (clamped + 0.5) * (width / pageCount);
  }
}

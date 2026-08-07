import 'package:flutter/widgets.dart';

/// SPEC-010 · Typography tokens (Objective 5 + 9).
///
/// The single source of truth for the app's type identity: one family, a
/// small set of intentional weights and the letter-spacing values that give
/// Savvy its tight, modern headline voice. [AppTheme] builds its `TextTheme`
/// from these tokens, and any bespoke text style in the app should reuse them
/// instead of re-declaring font details.
abstract final class AppTypography {
  const AppTypography._();

  static const String fontFamily = 'Inter';
  static const List<String> fontFamilyFallback = ['Roboto', 'sans-serif'];

  // Weights — the app uses a deliberately narrow range.
  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight semiBold = FontWeight.w600;
  static const FontWeight bold = FontWeight.w700;
  static const FontWeight heavy = FontWeight.w800;

  // Signature letter spacings.
  static const double displayTracking = -0.4;
  static const double titleTracking = -0.2;
  static const double bodyTracking = 0;

  /// The uppercase, wide-tracked section label (\"eyebrow\") used across the
  /// app for card and section headers.
  static const double eyebrowTracking = 1.4;

  /// A consistent eyebrow/section-label style. Callers pass the resolved
  /// muted color so the token stays theme-agnostic.
  static TextStyle eyebrow(Color color) => TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontSize: 12,
        fontWeight: semiBold,
        letterSpacing: eyebrowTracking,
        color: color,
      );
}

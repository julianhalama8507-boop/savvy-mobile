import 'package:flutter/material.dart';

/// Savvy Design System — neutral colour tokens (Review-003 repair pass).
///
/// Every screen and shared widget in the app paints exclusively through
/// these tokens (see `core/theme/app_theme.dart` and
/// `core/design/world_palette.dart`) — nothing in `lib/features` hard-codes a
/// hex value. That means the whole app's contrast problem — dashboard tiles
/// vanishing into the background, the "eaten" button reading as washed-out
/// gray, fridge/shopping surfaces losing world identity — traced back to a
/// single place: every neutral surface here had collapsed onto one identical
/// near-black hex. This file re-derives a real premium dark ramp (very-dark
/// black → charcoal → elevated gray) with a genuinely separated, vivid
/// purple brand accent, so the fix cascades through every screen without
/// touching a single feature file's logic.
class AppColors {
  const AppColors._();

  /// The app's single vivid brand accent — Dashboard purple. Used for every
  /// primary action (filled buttons incl. the "eaten" button, the Quick-Add
  /// FABs, active states, chart's budget curve) so the app reads as
  /// colourful and premium rather than desaturated. World screens still
  /// layer their own signature accent on top via `SavvyWorld.accent`.
  static const Color accent = Color(0xFF8B5CF6);

  /// The shared accent rendered as a *gradient* token — a light violet →
  /// deep purple sweep used behind FABs, headline shader masks and progress
  /// fills. World accents are always plain [Color]s (see [accent] and
  /// `SavvyWorld.accent`); anything a widget paints as a gradient — box
  /// decorations, `ShaderMask`s — uses an explicit [Gradient] like this one,
  /// so a colour never has to masquerade as a gradient.
  static const Gradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFA78BFA), Color(0xFF7C3AED)],
  );

  // ── Neutral base ramp ──────────────────────────────────────────────────
  // Very-dark-black → dark-gray → gray, per the Review-003 design language.
  // [background] is the darkest, premium charcoal/black base the whole shell
  // sits on; each surface tier above it is deliberately, visibly lighter so
  // cards and tiles never blend into the page behind them.
  static const Color background = Color(0xFF07070A);
  static const Color black = Color(0xFF050505);

  /// The primary card / tile surface. Clearly lighter than [background] so
  /// tiles separate from the page instead of reading as "too dark".
  static const Color surface = Color(0xFF181A20);

  /// One tier above [surface] — used for insets, progress tracks, chips and
  /// nested panels inside a card (e.g. loading skeletons, input fills).
  static const Color surfaceElevated = Color(0xFF20232B);

  /// The lightest neutral tier — reserved for tertiary elevation (e.g. a
  /// panel sitting on top of an already-elevated surface).
  static const Color surfaceVariant = Color(0xFF262A33);

  /// Hairline border/divider colour — visible against every surface tier
  /// above, unlike the old value which matched the background exactly and
  /// so never rendered as a border at all.
  static const Color border = Color(0xFF2E323C);
  static const Color divider = Color(0xFF2E323C);

  // ── World accents (mirrors `core/design/world_palette.dart`) ──────────
  static const Color purple = Color(0xFF8B5CF6); // Dashboard
  static const Color green = Color(0xFF22C55E); // Nutrition / success
  static const Color blue = Color(0xFF3B82F6); // Kitchen
  static const Color yellow = Color(0xFFF59E0B); // Shopping / warning
  static const Color red = Color(0xFFEF4444); // Finance / error

  // ── Semantic ──────────────────────────────────────────────────────────
  static const Color error = Color(0xFFEF4444);
  static const Color warning = Color(0xFFF59E0B);
  static const Color success = Color(0xFF22C55E);
  static const Color info = Color(0xFF3B82F6);

  /// The app's primary action colour — Dashboard purple. Used by
  /// `FilledButton`, active states, the "eaten" button and the chart's
  /// budget curve.
  static const Color primaryAccent = Color(0xFF8B5CF6);

  /// A softer companion tone paired with [primaryAccent] in two-tone
  /// gradients and used for secondary badges/icons across worlds.
  static const Color secondaryAccent = Color(0xFFE5E7EB);

  static const Color primary = Color(0xFF8B5CF6);
  static const Color secondary = Color(0xFFE5E7EB);

  // ── Text ────────────────────────────────────────────────────────────
  static const Color textPrimary = Color(0xFFF5F5F7);

  /// Genuinely muted secondary text — distinct from [textPrimary] (the old
  /// value was identical to it, so captions and labels never actually
  /// dimmed relative to headings).
  static const Color textMuted = Color(0xFF9CA3AF);
  static const Color textSecondary = Color(0xFF9CA3AF);
  static const Color disabled = Color(0xFF6B7280);
  static const Color muted = Color(0xFF9CA3AF);
  static const Color subtle = Color(0xFF9CA3AF);
  static const Color gray = Color(0xFF9AA0A6);

  // ── Surfaces on dark (colour-scheme plumbing) ──────────────────────────
  static const Color onBackground = Color(0xFFF5F5F7);
  static const Color onSurface = Color(0xFFF5F5F7);
  static const Color overlay = Color(0xCC000000);
  static const Color panel = Color(0xFF181A20);
  static const Color card = Color(0xFF181A20);
  static const Color shadow = Color(0xFF000000);

  static const Color transparent = Color(0x00000000);
  static const Color white = Color(0xFFF8FAFC);

  // ── PreAuth polar world (POL-57 Phase 4 — frozen art direction) ───────
  // The approved "premium simple-cartoon polar night" world shared by the
  // brand-loading reveal, Cold Open, Name/Account and the login-only
  // return path — see `features/preauth/widgets/polar_background.dart`.
  // Nothing in that feature hard-codes a hex value outside this block.

  /// Sky — deep navy at the top, shifting slightly blue-navy lower down.
  /// Never true black: the world must read as night, not a void.
  static const Color polarSkyDeep = Color(0xFF03050B);
  static const Color polarSkyMid = Color(0xFF0D1B33);

  /// Aurora — the approved mix is ~70% green/teal, ~20% cyan/blue, ~10%
  /// soft violet accent. [auroraGreen]/[auroraTeal] carry the bulk of the
  /// two hero/mid ribbons, [auroraCyan] cools their lower edge, and
  /// [auroraVioletAccent] is reserved for the faint depth-only soft band.
  static const Color auroraGreen = Color(0xFF34D399);
  static const Color auroraTeal = Color(0xFF2DD4BF);
  static const Color auroraCyan = Color(0xFF38BDF8);
  static const Color auroraVioletAccent = Color(0xFFA78BFA);

  /// Snow landscape — far ridge, mid field and the large foreground "Frost
  /// Shelf" the CTAs (and, later, the character) sit against.
  /// [frostShadow] doubles as the subtle navy/blue-violet undershading on
  /// the snow layers AND the primary CTA's drop shadow, so the whole world
  /// shares one shadow colour.
  static const Color frostFar = Color(0xFF1E2C4A);
  static const Color frostMid = Color(0xFFCBD9EE);
  static const Color frostForeground = Color(0xFFE7EEF9);
  static const Color frostShadow = Color(0xFF2A2E55);

  /// The bright frosty primary CTA — deliberately brighter/crisper than
  /// [frostForeground] (the ground it may sit on) so it always separates,
  /// backed by a [frostShadow] drop shadow for the rest of the contrast.
  static const Color frostButtonFill = Color(0xFFFAFCFF);
  static const Color frostButtonText = Color(0xFF0B1224);

  /// The thin top calibration/progress line's glow colour.
  static const Color calibrationGlow = Color(0xFFBFD9FF);

  static const Color starColor = Color(0xFFFFFFFF);

  /// The Name/Account/login-only auth card surface — a dark, navy-tinted
  /// tone distinct from the app's generic [surface] so the card still
  /// visibly belongs to the polar world, while staying opaque enough to
  /// keep text contrast strong (see [PolarAuthCard]'s doc comment for why
  /// this stays a solid tint rather than a translucent/glassmorphic fill).
  static const Color polarCard = Color(0xFF121B33);
  static const Color polarCardBorder = Color(0xFF2A3B63);
}

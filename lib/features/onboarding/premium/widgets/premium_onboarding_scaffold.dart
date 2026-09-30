import 'package:flutter/material.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../preauth/widgets/polar_auth_card.dart';
import '../../../preauth/widgets/polar_background.dart';

/// POL-57 Phase 5 — the shared premium-world layout every Premium
/// Onboarding V2 screen mounts inside, reusing the exact approved Phase 4
/// visual system (the same [PolarBackground] world, the same
/// [PolarAuthCard] content shell already used across PreAuth) rather than
/// inventing a parallel look. `PolarAuthCard` already solves keyboard
/// safety, tablet-width capping and overflow-safe scrolling, so every
/// screen built on this scaffold inherits that for free.
///
/// Input-heavy screens should pass [PolarWorldIntensity.quiet] (the
/// default) so the card stays the clear focal point; the more scenic
/// screens (Companion Choice, First Proof, Ready) may pass
/// [PolarWorldIntensity.rich].
class PremiumOnboardingScaffold extends StatelessWidget {
  const PremiumOnboardingScaffold({
    super.key,
    required this.stageIndex,
    required this.stageCount,
    required this.child,
    this.intensity = PolarWorldIntensity.quiet,
  });

  /// 0-based index into the mandatory-gate sequence, for the thin top
  /// progress cue. The tail screens (First Proof onward) pass
  /// `stageIndex == stageCount - 1` — a full bar — since nothing after the
  /// mandatory gates is itself a "step" with its own fraction.
  final int stageIndex;
  final int stageCount;
  final PolarWorldIntensity intensity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // See PolarAuthCard: the card owns keyboard insets; the world
      // background must keep its full size.
      resizeToAvoidBottomInset: false,
      backgroundColor: AppColors.polarSkyDeep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PolarBackground(intensity: intensity),
          SafeArea(
            child: Stack(
              children: [
                Positioned.fill(child: PolarAuthCard(child: child)),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _PremiumProgressLine(
                    fraction:
                        stageCount <= 0 ? 1.0 : (stageIndex + 1) / stageCount,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A real, honest progress indicator for the mandatory-gate sequence —
/// deliberately distinct from PreAuth's [CalibrationLine] (a constant,
/// non-advancing presence by design; see that widget's own doc comment).
/// Premium Onboarding genuinely has a known number of mandatory steps, so
/// showing real progress here is truthful, not decorative.
class _PremiumProgressLine extends StatelessWidget {
  const _PremiumProgressLine({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final clamped = fraction.clamp(0.0, 1.0);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Center(
          child: FractionallySizedBox(
            widthFactor: 0.32,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
              widthFactor: clamped,
              alignment: Alignment.centerLeft,
              child: Container(
                height: 3,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: AppColors.calibrationGlow,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.calibrationGlow.withValues(alpha: 0.35),
                      blurRadius: 10,
                      spreadRadius: 1,
                    ),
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

/// Thin animated wrapper around [FractionallySizedBox.widthFactor] — no
/// such widget exists in the framework, and the effect is simple enough
/// that pulling in an animation package for it would be overkill.
class AnimatedFractionallySizedBox extends ImplicitlyAnimatedWidget {
  const AnimatedFractionallySizedBox({
    super.key,
    required this.widthFactor,
    required this.alignment,
    required this.child,
    required super.duration,
    super.curve,
  });

  final double widthFactor;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  ImplicitlyAnimatedWidgetState<AnimatedFractionallySizedBox> createState() =>
      _AnimatedFractionallySizedBoxState();
}

class _AnimatedFractionallySizedBoxState
    extends AnimatedWidgetBaseState<AnimatedFractionallySizedBox> {
  Tween<double>? _widthFactor;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _widthFactor =
        visitor(
              _widthFactor,
              widget.widthFactor,
              (value) => Tween<double>(begin: value as double),
            )
            as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: _widthFactor?.evaluate(animation) ?? widget.widthFactor,
      alignment: widget.alignment,
      child: widget.child,
    );
  }
}

/// Shared back button + title block every gated screen starts its content
/// with when [onBack] is non-null — matches the same inline (not
/// floating), comfortably-tappable back-arrow-then-title pattern already
/// established by `NameStepView`/`AccountStepView`.
class PremiumStageHeader extends StatelessWidget {
  const PremiumStageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onBack != null) ...[
          IconButton(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
            color: AppColors.textMuted,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          ),
          const SizedBox(height: Spacing.sm),
        ],
        Text(title, style: theme.textTheme.headlineSmall),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
        ],
        const SizedBox(height: Spacing.lg),
      ],
    );
  }
}

/// A single selectable choice tile — the shared primitive behind every
/// single-pick screen (Companion, Primary Goal, Household Reality, Food
/// Mode). Deliberately plain (no icon-per-emotion illustration system) so
/// it stays honest premium chrome rather than inventing new brand
/// iconography this pass was never asked to design.
class PremiumChoiceTile extends StatelessWidget {
  const PremiumChoiceTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Material(
        color:
            selected
                ? AppColors.calibrationGlow.withValues(alpha: 0.12)
                : AppColors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(Corners.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(Corners.md),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Corners.md),
              border: Border.all(
                color:
                    selected
                        ? AppColors.calibrationGlow
                        : AppColors.polarCardBorder,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.bodyLarge),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color:
                      selected
                          ? AppColors.calibrationGlow
                          : AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

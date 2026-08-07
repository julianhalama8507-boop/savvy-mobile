import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../models/today_models.dart';

/// SPEC-003.1 — The Interactive Meal Experience.
///
/// The static hero tile became an engaging, smoothly expandable storytelling
/// widget. Collapsed it shows the North Star decision (recipe, minutes, kcal,
/// Magic Tap). Expanding it reveals:
///  * an aesthetic recipe-image placeholder (real images plug in via
///    `Recipe.imageUrl` in SPEC-004 without touching this widget),
///  * the clean step-by-step preparation overview,
///  * the detailed macronutrient breakdown (protein / carbs / fat).
///
/// The expansion uses an [AnimatedSize] with an `easeOutCubic` curve plus a
/// cross-faded chevron and haptic feedback — no jump cuts.
class ExpandableMealCard extends StatefulWidget {
  const ExpandableMealCard({
    super.key,
    required this.recommendation,
    required this.dayState,
    required this.busy,
    required this.onEaten,
    required this.onSkip,
    required this.onReroll,
  });

  final Recommendation recommendation;
  final String dayState;

  /// True while a mutation (Magic Tap / skip / reroll) is in flight.
  final bool busy;
  final VoidCallback onEaten;
  final VoidCallback onSkip;
  final VoidCallback onReroll;

  @override
  State<ExpandableMealCard> createState() => _ExpandableMealCardState();
}

class _ExpandableMealCardState extends State<ExpandableMealCard> {
  bool _expanded = false;

  void _toggle() {
    HapticFeedback.selectionClick();
    setState(() => _expanded = !_expanded);
  }

  @override
  void didUpdateWidget(covariant ExpandableMealCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new recommendation (reroll / next slot) collapses the card so the
    // user always starts from the clean decision view.
    if (oldWidget.recommendation.planId != widget.recommendation.planId) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.recommendation.hasRecommendation) {
      return _DayCompleteCard(dayState: widget.dayState);
    }

    final theme = Theme.of(context);
    final recipe = widget.recommendation.recipe!;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primaryAccent.withValues(alpha: 0.16),
            AppColors.surface,
          ],
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: _toggle,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _slotLabel(widget.recommendation.slot),
                      style: theme.textTheme.labelMedium,
                    ),
                    const Spacer(),
                    if (widget.recommendation.reason != null &&
                        widget.recommendation.reason!.isNotEmpty)
                      Flexible(
                        child:
                            _ReasonBadge(reason: widget.recommendation.reason!),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        recipe.name,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(fontSize: 26),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: const Icon(
                        Icons.expand_more_rounded,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _MetaChip(
                        icon: Icons.schedule_rounded,
                        label: '${recipe.minutes} Min'),
                    const SizedBox(width: 8),
                    _MetaChip(
                        icon: Icons.local_fire_department_rounded,
                        label: '${recipe.kcal} kcal'),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _expanded
                      ? _ExpandedStory(recipe: recipe)
                      : const SizedBox(width: double.infinity),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: widget.busy ? null : widget.onEaten,
                  child: widget.busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: Colors.white),
                        )
                      : const Text('✓ Gegessen'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: widget.busy ? null : widget.onReroll,
                        icon: const Icon(Icons.autorenew_rounded, size: 18),
                        label: const Text('Neu würfeln'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: widget.busy ? null : widget.onSkip,
                        icon: const Icon(Icons.skip_next_rounded, size: 18),
                        label: const Text('Überspringen'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _slotLabel(String? slot) => switch (slot) {
        'breakfast' => 'FRÜHSTÜCK',
        'lunch' => 'MITTAGESSEN',
        'dinner' => 'ABENDESSEN',
        'snack' => 'SNACK',
        _ => (slot ?? 'NÄCHSTE MAHLZEIT').toUpperCase(),
      };
}

/// The revealed storytelling section: image placeholder → steps → macros.
class _ExpandedStory extends StatelessWidget {
  const _ExpandedStory({required this.recipe});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = recipe.steps;
    final nutrition = recipe.nutrition;
    final prefix = nutrition.isEstimated ? '≈ ' : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        _RecipeImagePlaceholder(recipe: recipe),
        const SizedBox(height: 18),
        Text('ZUBEREITUNG', style: theme.textTheme.labelMedium),
        const SizedBox(height: 10),
        if (steps.isEmpty)
          Text(
            'Für dieses Rezept liegen noch keine Schritte vor.',
            style:
                theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          )
        else
          for (var i = 0; i < steps.length; i++) ...[
            _StepRow(index: i + 1, text: steps[i], last: i == steps.length - 1),
          ],
        const SizedBox(height: 16),
        Text('MAKRONÄHRSTOFFE', style: theme.textTheme.labelMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _MacroPill(
                label: 'Protein',
                value: '$prefix${nutrition.proteinG.toStringAsFixed(0)} g',
                color: AppColors.success,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MacroPill(
                label: 'Carbs',
                value: '$prefix${nutrition.carbsG.toStringAsFixed(0)} g',
                color: AppColors.secondaryAccent,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MacroPill(
                label: 'Fett',
                value: '$prefix${nutrition.fatG.toStringAsFixed(0)} g',
                color: AppColors.warning,
              ),
            ),
          ],
        ),
        if (nutrition.isEstimated) ...[
          const SizedBox(height: 8),
          Text(
            '≈ geschätzt aus ${recipe.kcal} kcal — exakte Makros kommen mit '
            'der Rezept-API (SPEC-004).',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ],
    );
  }
}

/// Aesthetic recipe image placeholder. Once `Recipe.imageUrl` is delivered
/// (SPEC-004), the network image simply replaces the gradient artwork —
/// same frame, same rounding, zero refactoring.
class _RecipeImagePlaceholder extends StatelessWidget {
  const _RecipeImagePlaceholder({required this.recipe});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = recipe.imageUrl;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 150,
        width: double.infinity,
        child: url != null && url.isNotEmpty
            ? Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _placeholderArt(theme),
              )
            : _placeholderArt(theme),
      ),
    );
  }

  Widget _placeholderArt(ThemeData theme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.secondaryAccent.withValues(alpha: 0.35),
            AppColors.primaryAccent.withValues(alpha: 0.20),
            AppColors.surfaceElevated,
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -18,
            top: -18,
            child: Icon(
              Icons.restaurant_menu_rounded,
              size: 120,
              color: Colors.white.withValues(alpha: 0.07),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.background.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.image_outlined,
                          size: 13, color: AppColors.textMuted),
                      SizedBox(width: 5),
                      Text(
                        'Rezeptbild folgt mit SPEC-004',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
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

class _StepRow extends StatelessWidget {
  const _StepRow({required this.index, required this.text, required this.last});

  final int index;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$index',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 14),
              child: Text(text, style: theme.textTheme.bodyMedium),
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroPill extends StatelessWidget {
  const _MacroPill({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}

class _ReasonBadge extends StatelessWidget {
  const _ReasonBadge({required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.secondaryAccent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: AppColors.secondaryAccent.withValues(alpha: 0.5)),
      ),
      child: Text(
        reason,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary)),
        ],
      ),
    );
  }
}

/// Rendered when the backend reports no pending recommendation
/// (e.g. `DAY_COMPLETE`).
class _DayCompleteCard extends StatelessWidget {
  const _DayCompleteCard({required this.dayState});

  final String dayState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final complete = dayState == 'DAY_COMPLETE';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              complete ? Icons.emoji_events_rounded : Icons.nightlight_round,
              color: AppColors.success,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              complete ? 'Tag abgeschlossen! 🎉' : 'Keine Empfehlung offen',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              complete
                  ? 'Alle Mahlzeiten für heute sind erledigt.'
                  : 'Aktuell gibt es keinen offenen Slot.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

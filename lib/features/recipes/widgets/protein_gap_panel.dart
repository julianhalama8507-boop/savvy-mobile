import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../../onboarding/models/onboarding_models.dart' show DietaryPreference;
import '../../profile/state/profile_controller.dart';
import '../models/protein_resolution.dart';
import '../models/recipe_models.dart';
import '../state/recipes_controller.dart';

/// The concrete answer to a Today "protein gap" (`nutrition_gap`): instead
/// of a generic Nutrition screen, the user sees how much protein is still
/// open and ONE real, deterministically chosen meal (plus a few
/// alternatives) built from real nutrition snapshots — see
/// [resolveProteinGap] for the exact rules.
///
/// Nothing here persists or plans anything by itself: every action is an
/// explicit tap, and importing/planning goes through the screen's existing
/// flows via the callbacks.
///
/// Truthful about Today context: with "Kein Kochen" / "Unterwegs" active it
/// never proposes a dish to cook — it offers logging a meal or planning
/// instead.
class ProteinGapPanel extends ConsumerWidget {
  const ProteinGapPanel({
    super.key,
    required this.gap,
    required this.saved,
    required this.onPlanSaved,
    required this.onImportStarter,
    required this.onLogMeal,
    required this.onPlanWeek,
    required this.onBackToToday,
  });

  final ProteinGapContext gap;

  /// The user's saved recipes (already loaded by the screen).
  final List<Recipe> saved;

  /// Plan a saved recipe (opens the existing plan-a-meal sheet).
  final void Function(Recipe recipe) onPlanSaved;

  /// "Übernehmen & einplanen" for a starter entry (imports it, then opens
  /// the existing plan-a-meal sheet).
  final void Function(StarterRecipe starter) onImportStarter;

  final VoidCallback onLogMeal;
  final VoidCallback onPlanWeek;
  final VoidCallback onBackToToday;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final grams = gap.remainingProteinG.round();

    return Container(
      key: const ValueKey('protein-gap-panel'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(
        Spacing.pageGutter,
        Spacing.md,
        Spacing.pageGutter,
        0,
      ),
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.bolt_rounded,
                size: 18,
                color: AppColors.secondaryAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Noch etwa $grams g Protein offen',
                  key: const ValueKey('protein-gap-header'),
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          if (gap.cookingBlocked)
            _noCooking(context)
          else
            _suggestion(context, ref),
          const SizedBox(height: Spacing.sm),
          Row(
            children: [
              if (gap.cookingBlocked) ...[
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('protein-gap-log-meal'),
                    onPressed: onLogMeal,
                    child: const Text('Mahlzeit loggen'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
              ],
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('protein-gap-plan-week'),
                  onPressed: onPlanWeek,
                  child: const Text('Woche planen'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _noCooking(BuildContext context) {
    return Text(
      'Du hast „Kein Kochen“ bzw. „Unterwegs“ aktiviert – deshalb schlage '
      'ich gerade kein Gericht zum Kochen vor. Logge, was du isst, oder '
      'plane für später.',
      key: const ValueKey('protein-gap-no-cooking'),
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
    );
  }

  Widget _suggestion(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final profile = ref.watch(profileControllerProvider);
    final starters = ref.watch(starterCatalogProvider);

    if (profile.isLoading || starters.isLoading) {
      return Row(
        key: const ValueKey('protein-gap-loading'),
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text('Suche passende Mahlzeit …', style: theme.textTheme.bodySmall),
        ],
      );
    }
    if (profile.hasError) {
      // Diet cannot be verified — better no concrete pick than a wrong one.
      return Text(
        'Dein Ernährungsprofil konnte nicht geladen werden – deshalb '
        'schlage ich kein konkretes Gericht vor. Nutze die Suche unten '
        'oder plane deine Woche.',
        key: const ValueKey('protein-gap-none'),
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      );
    }

    final DietaryPreference? dietary =
        profile.valueOrNull?.dietaryProfile?.dietaryPreference;
    // A failed catalog load only removes the starter fallback.
    final resolution = resolveProteinGap(
      remainingProteinG: gap.remainingProteinG,
      remainingKcal: gap.remainingKcal,
      saved: saved,
      starters: starters.valueOrNull ?? const [],
      plannedToday: gap.plannedToday,
      dietary: dietary,
    );

    final best = resolution.best;
    if (best == null) {
      return Text(
        'Aktuell passt kein Rezept mit bekanntem Proteingehalt gut zu '
        'deiner Lücke. Suche unten in deinen Rezepten oder im Katalog – '
        'oder plane deine Woche.',
        key: const ValueKey('protein-gap-none'),
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CandidateCard(
          key: const ValueKey('protein-gap-best'),
          candidate: best,
          highlighted: true,
          onPlanSaved: onPlanSaved,
          onImportStarter: onImportStarter,
          onBackToToday: onBackToToday,
        ),
        if (resolution.alternatives.isNotEmpty) ...[
          const SizedBox(height: Spacing.md),
          Text(
            'ALTERNATIVEN',
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: Spacing.xs),
          for (final alt in resolution.alternatives)
            _CandidateCard(
              key: ValueKey('protein-gap-alt-${alt.source.name}-${alt.id}'),
              candidate: alt,
              highlighted: false,
              onPlanSaved: onPlanSaved,
              onImportStarter: onImportStarter,
              onBackToToday: onBackToToday,
            ),
        ],
      ],
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({
    super.key,
    required this.candidate,
    required this.highlighted,
    required this.onPlanSaved,
    required this.onImportStarter,
    required this.onBackToToday,
  });

  final ProteinCandidate candidate;
  final bool highlighted;
  final void Function(Recipe recipe) onPlanSaved;
  final void Function(StarterRecipe starter) onImportStarter;
  final VoidCallback onBackToToday;

  static String _fmt(double v) => v.round().toString();

  String get _sourceLabel => switch (candidate.source) {
    ProteinCandidateSource.plannedToday => 'Heute schon eingeplant',
    ProteinCandidateSource.saved => 'Aus deinen Rezepten',
    ProteinCandidateSource.starter => 'Aus dem Rezept-Katalog',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final servingsNote =
        candidate.source == ProteinCandidateSource.plannedToday
            ? '${candidate.servings} Portion(en)'
            : 'pro Portion';
    final ingredients =
        candidate.recipe?.ingredients
            .map((i) => '${i.displayName} · ${_qty(i.quantity)} ${i.unit}')
            .toList() ??
        candidate.starter?.ingredients
            .map((i) => '${i.displayName} · ${_qty(i.quantity)} ${i.unit}')
            .toList() ??
        const <String>[];

    final Widget action = switch (candidate.source) {
      ProteinCandidateSource.plannedToday => TextButton(
        onPressed: onBackToToday,
        child: const Text('Zu Heute'),
      ),
      ProteinCandidateSource.saved => TextButton(
        onPressed: () => onPlanSaved(candidate.recipe!),
        child: const Text('Für Mahlzeit einplanen'),
      ),
      ProteinCandidateSource.starter => TextButton(
        onPressed: () => onImportStarter(candidate.starter!),
        child: const Text('Übernehmen & einplanen'),
      ),
    };

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: Spacing.xs),
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlighted ? AppColors.accent : AppColors.border,
          width: highlighted ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (highlighted)
            Text(
              'BESTE PASSUNG',
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.accent,
              ),
            ),
          Text(candidate.name, style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(
            '${_fmt(candidate.proteinG)} g Protein · '
            '${_fmt(candidate.kcal)} kcal · $servingsNote',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          Text(
            _sourceLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          if (highlighted && ingredients.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Text(
                'Zutaten: ${ingredients.join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ),
          Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }

  static String _qty(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

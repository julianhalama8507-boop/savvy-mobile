import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../onboarding/models/onboarding_models.dart' show BodyProfileBounds, GoalType;
import '../../onboarding/widgets/spring_selection_tile.dart';
import '../models/profile_models.dart';
import '../state/nutrition_recalculation_controller.dart';

/// The "Ziel neu berechnen" flow (SPEC-015A): goal selection -> server
/// preview -> explicit review -> explicit confirm. [existing] (the
/// currently confirmed baseline, if any) is shown as the "AKTUELL" side of
/// the before/after comparison — this widget itself never computes or
/// invents a recommendation; every number comes from the backend.
Future<void> showRecalculationSheet(BuildContext context, NutritionBaseline? existing) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _RecalculationSheet(existing: existing),
    ),
  );
}

class _RecalculationSheet extends ConsumerStatefulWidget {
  const _RecalculationSheet({required this.existing});

  final NutritionBaseline? existing;

  @override
  ConsumerState<_RecalculationSheet> createState() => _RecalculationSheetState();
}

class _RecalculationSheetState extends ConsumerState<_RecalculationSheet> {
  @override
  void initState() {
    super.initState();
    // Preselect the existing confirmed goal, if any — same goal semantics
    // as onboarding, never a separate "Profile goal" concept.
    Future.microtask(() => ref
        .read(nutritionRecalculationControllerProvider.notifier)
        .initializeFromExisting(widget.existing));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(nutritionRecalculationControllerProvider);
    final theme = Theme.of(context);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('Ziel neu berechnen', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            if (state.staleConflict) ...[
              _StaleConflictBanner(onRecalculate: () =>
                  ref.read(nutritionRecalculationControllerProvider.notifier).calculate()),
              const SizedBox(height: 16),
            ],
            if (state.preview == null) ...[
              _GoalSelector(state: state),
            ] else ...[
              _PreviewComparison(
                existing: widget.existing,
                preview: state.preview!,
                calorieAdjustmentKcal: state.calorieAdjustmentKcal,
                isConfirming: state.isConfirming,
                onAdjust:
                    (delta) => ref
                        .read(nutritionRecalculationControllerProvider.notifier)
                        .adjustCalorieTarget(delta),
              ),
            ],
            if (state.error != null) ...[
              const SizedBox(height: 12),
              Text(state.error!,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: (state.isCalculating || state.isConfirming)
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Abbrechen'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _primaryActionEnabled(state)
                        ? () => _onPrimaryAction(context, state)
                        : null,
                    child: (state.isCalculating || state.isConfirming)
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(state.preview == null ? 'Vorschau berechnen' : 'Übernehmen'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  bool _primaryActionEnabled(RecalculationState state) {
    if (state.isCalculating || state.isConfirming) return false;
    if (state.preview == null) return state.canCalculate;
    return true;
  }

  Future<void> _onPrimaryAction(BuildContext context, RecalculationState state) async {
    final notifier = ref.read(nutritionRecalculationControllerProvider.notifier);
    if (state.preview == null) {
      await notifier.calculate();
      return;
    }
    if (state.calorieAdjustmentKcal != 0) {
      // A manual override is explicit: warn, never present it as medical
      // approval, and require a deliberate confirmation.
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Ziel manuell angepasst'),
          content: Text(
            'Du weichst um ${state.calorieAdjustmentKcal > 0 ? '+' : ''}'
            '${state.calorieAdjustmentKcal} kcal von der berechneten Empfehlung ab. '
            'Das ist keine medizinische Empfehlung oder Freigabe. Bei Fragen zu '
            'deiner Ernährung sprich mit einer Fachperson. Die berechnete '
            'Empfehlung kannst du jederzeit wieder übernehmen.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              key: const Key('manual-override-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Trotzdem übernehmen'),
            ),
          ],
        ),
      );
      if (proceed != true || !context.mounted) return;
    }
    final confirmed = await notifier.confirm();
    if (confirmed && context.mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Neues Ziel bestätigt.')),
      );
    }
  }
}

class _StaleConflictBanner extends StatelessWidget {
  const _StaleConflictBanner({required this.onRecalculate});

  final VoidCallback onRecalculate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Deine Körperdaten haben sich geändert. Die Empfehlung wird neu berechnet.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(onPressed: onRecalculate, child: const Text('Neu berechnen')),
          ),
        ],
      ),
    );
  }
}

class _GoalSelector extends ConsumerWidget {
  const _GoalSelector({required this.state});

  final RecalculationState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final notifier = ref.read(nutritionRecalculationControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Ziel', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        ...GoalType.values.map(
          (goal) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: goal.label,
              subtitle: goal.subtitle,
              selected: state.goalType == goal,
              onTap: () => notifier.selectGoal(goal),
            ),
          ),
        ),
        if (state.goalType == GoalType.weightChange) ...[
          const SizedBox(height: 8),
          TextFormField(
            initialValue: state.weightChangeRateKgPerWeek?.toString(),
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^-?[0-9]*[.,]?[0-9]*$')),
            ],
            decoration: InputDecoration(
              labelText: 'Tempo (kg/Woche)',
              helperText:
                  '${BodyProfileBounds.minWeightChangeRateKgPerWeek} bis '
                  '${BodyProfileBounds.maxWeightChangeRateKgPerWeek} — negativ zum Abnehmen',
            ),
            onChanged: (v) {
              final rate = double.tryParse(v.trim().replaceAll(',', '.'));
              if (rate != null) notifier.setWeightChangeRate(rate);
            },
          ),
        ],
      ],
    );
  }
}

class _PreviewComparison extends StatelessWidget {
  const _PreviewComparison({
    required this.existing,
    required this.preview,
    required this.calorieAdjustmentKcal,
    required this.isConfirming,
    required this.onAdjust,
  });

  final NutritionBaseline? existing;
  final NutritionBaselinePreview preview;
  final int calorieAdjustmentKcal;
  final bool isConfirming;
  final ValueChanged<int> onAdjust;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final int newCalories = preview.dailyCalories + calorieAdjustmentKcal;
    final int? currentCalories = existing?.dailyCalories;
    final delta = currentCalories == null ? null : newCalories - currentCalories;
    // POL-57 pre-beta pass — once the user adjusts, the preview's own
    // protein/carbs/fat no longer describe the final (adjusted) target;
    // the backend recalculates those for the adjusted figure only on
    // confirm. Showing them here would be stale/misleading, so the macro
    // tiles are only shown for the unadjusted figure.
    final bool adjusted = calorieAdjustmentKcal != 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (currentCalories != null) ...[
          _ComparisonRow(label: 'AKTUELL', value: '$currentCalories kcal/Tag'),
          const SizedBox(height: 6),
        ],
        if (adjusted) ...[
          // The original calculation stays visible next to the override.
          _ComparisonRow(label: 'BERECHNET', value: '${preview.dailyCalories} kcal/Tag'),
          const SizedBox(height: 6),
        ],
        _ComparisonRow(
          label: adjusted ? 'DEIN ZIEL (MANUELL)' : 'NEUE EMPFEHLUNG',
          value: '$newCalories kcal/Tag',
          emphasize: true,
        ),
        if (delta != null) ...[
          const SizedBox(height: 6),
          _ComparisonRow(
            label: 'ÄNDERUNG',
            value: '${delta > 0 ? '+' : ''}$delta kcal/Tag',
            valueColor: delta == 0
                ? AppColors.textMuted
                : (delta < 0 ? AppColors.success : AppColors.warning),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton(
              onPressed: isConfirming ? null : () => onAdjust(-50),
              child: const Text('-50'),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: isConfirming ? null : () => onAdjust(50),
              child: const Text('+50'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (adjusted) ...[
          Container(
            key: const Key('manual-override-warning'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Manuelle Anpassung: Das ist keine medizinische Empfehlung. '
              'Die berechnete Empfehlung bleibt oben sichtbar.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Makros werden für dein angepasstes Ziel neu berechnet, sobald du '
            'bestätigst.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ] else
          Row(
            children: [
              Expanded(
                child: _MacroTile(
                  label: 'Protein',
                  value: '${preview.proteinG} g',
                  previous: existing != null ? '${existing!.proteinG} g' : null,
                ),
              ),
              Expanded(
                child: _MacroTile(
                  label: 'Kohlenhydrate',
                  value: '${preview.carbsG} g',
                  previous: existing != null ? '${existing!.carbsG} g' : null,
                ),
              ),
              Expanded(
                child: _MacroTile(
                  label: 'Fett',
                  value: '${preview.fatG} g',
                  previous: existing != null ? '${existing!.fatG} g' : null,
                ),
              ),
            ],
          ),
        const SizedBox(height: 12),
        Text(
          'Erhaltung ca. ${preview.tdee.round()} kcal (TDEE)',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        if (preview.clampedToMinimum) ...[
          const SizedBox(height: 6),
          Text(
            'Aus Sicherheitsgründen auf ein Mindestkalorienniveau angehoben.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
          ),
        ],
      ],
    );
  }
}

class _ComparisonRow extends StatelessWidget {
  const _ComparisonRow({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.valueColor,
  });

  final String label;
  final String value;
  final bool emphasize;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(
          value,
          style: (emphasize ? theme.textTheme.titleMedium : theme.textTheme.bodyMedium)
              ?.copyWith(color: valueColor, fontWeight: emphasize ? FontWeight.w800 : null),
        ),
      ],
    );
  }
}

class _MacroTile extends StatelessWidget {
  const _MacroTile({required this.label, required this.value, this.previous});

  final String label;
  final String value;
  final String? previous;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(label, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (previous != null && previous != value)
          Text('vorher $previous',
              style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

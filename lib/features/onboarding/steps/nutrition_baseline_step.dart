import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

/// SPEC-011C — implements `nutrition_baseline_requirements` exactly:
/// persist body profile (already done in [BodyProfileStep]) → call
/// `POST /users/me/nutrition-baseline/calculate` → show the returned
/// preview → user explicitly confirms → persist via
/// `POST /users/me/nutrition-baseline/confirm`. No calorie or macro figure
/// on this screen is ever computed in Dart; every number shown comes
/// straight from a backend response.
///
/// "Weiter" only unlocks once [OnboardingDraft.baselineIsConfirmed] is
/// true — the user must have actually seen and confirmed a real preview,
/// never an assumed one.
///
/// SPEC-011C correction pass (CTO review):
///  * [GoalType] has no default (finding 3) — nothing is selected until
///    the user taps a tile; "Ziel berechnen" stays disabled until they do
///    (`OnboardingDraft.goalInputValid`).
///  * Changing the goal or the weight-change rate already invalidated any
///    existing preview/confirmation before this correction pass and
///    continues to (`OnboardingFlowController.setGoalType`/
///    `setWeightChangeRate`) — body-profile changes now do the same
///    (finding 1), enforced upstream in [BodyProfileStep]'s controller
///    calls, not duplicated here.
///  * No longer renders `stepError` inline — the bottom bar is the only
///    place errors are shown (finding 7).
class NutritionBaselineStep extends ConsumerWidget {
  const NutritionBaselineStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final draft = flow.draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return OnboardingStepScaffold(
      title: 'Dein Ernährungsziel',
      subtitle: 'POLAWARE berechnet dein Kalorien- und Makroziel für dich.',
      children: [
        Text('Was ist dein Ziel?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        ...GoalType.values.map(
          (goal) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: goal.label,
              subtitle: goal.subtitle,
              selected: draft.goalType == goal,
              onTap: () => controller.setGoalType(goal),
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.standard,
          curve: Motion.standardCurve,
          alignment: Alignment.topCenter,
          child: !draft.goalNeedsRate
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 6),
                  child: _WeightChangeRateField(
                    value: draft.weightChangeRateKgPerWeek,
                    onChanged: controller.setWeightChangeRate,
                  ),
                ),
        ),
        const SizedBox(height: 20),
        _CalculateSection(
          draft: draft,
          isCalculating: flow.isCalculatingBaseline,
          isConfirming: flow.isConfirmingBaseline,
          onCalculate: draft.goalInputValid ? controller.calculateBaseline : null,
          onConfirm: draft.baselinePreview != null ? controller.confirmBaseline : null,
        ),
      ],
    );
  }
}

class _WeightChangeRateField extends StatelessWidget {
  const _WeightChangeRateField({required this.value, required this.onChanged});

  final double? value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Tempo (kg pro Woche)', style: theme.textTheme.titleSmall),
        Text(
          'Negativ = abnehmen, positiv = zunehmen.',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        Slider(
          value: value ?? 0,
          min: BodyProfileBounds.minWeightChangeRateKgPerWeek,
          max: BodyProfileBounds.maxWeightChangeRateKgPerWeek,
          divisions: 20,
          label: '${(value ?? 0).toStringAsFixed(2)} kg/Woche',
          onChanged: onChanged,
          onChangeEnd: (_) => HapticFeedback.selectionClick(),
        ),
      ],
    );
  }
}

class _CalculateSection extends StatelessWidget {
  const _CalculateSection({
    required this.draft,
    required this.isCalculating,
    required this.isConfirming,
    required this.onCalculate,
    required this.onConfirm,
  });

  final OnboardingDraft draft;
  final bool isCalculating;
  final bool isConfirming;
  final VoidCallback? onCalculate;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = draft.baselinePreview;
    final confirmed = draft.confirmedBaseline;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonal(
          onPressed: isCalculating ? null : onCalculate,
          child: isCalculating
              ? const SizedBox(
                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
              : Text(preview == null ? 'Ziel berechnen' : 'Neu berechnen'),
        ),
        if (preview != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: AppColors.surface,
              border: Border.all(
                color: confirmed != null ? AppColors.success : AppColors.border,
              ),
            ),
            child: Column(
              children: [
                Text(
                  '${preview.dailyCalories} kcal / Tag',
                  style: theme.textTheme.headlineMedium
                      ?.copyWith(color: AppColors.primaryAccent, fontSize: 26),
                ),
                const SizedBox(height: 4),
                if (preview.clampedToMinimum)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Auf ein sicheres Minimum angehoben.',
                      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
                    ),
                  ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _MacroChip(label: 'Protein', grams: preview.proteinG, color: AppColors.success),
                    _MacroChip(label: 'Carbs', grams: preview.carbsG, color: AppColors.warning),
                    _MacroChip(label: 'Fett', grams: preview.fatG, color: AppColors.secondaryAccent),
                  ],
                ),
                if (preview.sexAssumptionNote.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    preview.sexAssumptionNote,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (confirmed == null)
            FilledButton(
              onPressed: isConfirming ? null : onConfirm,
              child: isConfirming
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : const Text('Ziel bestätigen'),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle_rounded, size: 18, color: AppColors.success),
                const SizedBox(width: 6),
                Text('Bestätigt', style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.success)),
              ],
            ),
        ],
      ],
    );
  }
}

class _MacroChip extends StatelessWidget {
  const _MacroChip({required this.label, required this.grams, required this.color});

  final String label;
  final int grams;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text('${grams}g',
            style: theme.textTheme.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w800)),
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

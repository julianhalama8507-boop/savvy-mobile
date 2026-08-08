import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

class ProfileStep extends ConsumerWidget {
  const ProfileStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);
    final macros = draft.macroPreview;

    return OnboardingStepScaffold(
      title: 'Deine Ernährung',
      subtitle: 'Damit Rezeptvorschläge und Kalorienziel gleich passen.',
      children: [
        Text('Ernährungsweise', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        ...DietaryPreference.values.map(
          (pref) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: pref.label,
              subtitle: pref.subtitle,
              selected: draft.dietaryPreference == pref,
              onTap: () => controller.setDietaryPreference(pref),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text('Tägliches Kalorienziel', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          '${draft.calorieGoal} kcal',
          style: theme.textTheme.headlineMedium
              ?.copyWith(color: AppColors.primaryAccent, fontSize: 28),
        ),
        Slider(
          value: draft.calorieGoal.toDouble(),
          min: 1200,
          max: 4000,
          divisions: 140,
          label: '${draft.calorieGoal} kcal',
          onChanged: (v) => controller.setCalorieGoal(v.round()),
          onChangeEnd: (_) => HapticFeedback.selectionClick(),
        ),
        const SizedBox(height: 8),
        AnimatedSwitcher(
          duration: Motion.fast,
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: Container(
            key: ValueKey(draft.calorieGoal),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _MacroPreviewChip(label: 'Protein', grams: macros.proteinG, color: AppColors.success),
                _MacroPreviewChip(label: 'Carbs', grams: macros.carbsG, color: AppColors.warning),
                _MacroPreviewChip(label: 'Fett', grams: macros.fatG, color: AppColors.secondaryAccent),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '≈ automatische Aufteilung, später in den Einstellungen anpassbar.',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

class _MacroPreviewChip extends StatelessWidget {
  const _MacroPreviewChip({required this.label, required this.grams, required this.color});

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

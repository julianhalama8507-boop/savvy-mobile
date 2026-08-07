import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

class SetupStep extends ConsumerWidget {
  const SetupStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return OnboardingStepScaffold(
      title: 'Willkommen bei Savvy',
      subtitle: 'Ein paar Basics, dann bist du startklar.',
      children: [
        Text('Wie sollen wir dich nennen?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        TextFormField(
          initialValue: draft.householdName,
          onChanged: controller.setHouseholdName,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'z. B. Familie Weber',
            prefixIcon: Icon(Icons.badge_outlined),
          ),
        ),
        const SizedBox(height: 28),
        Text('Wer lebt im Haushalt?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        ...HouseholdModel.values.map(
          (model) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: model.label,
              subtitle: model.subtitle,
              selected: draft.householdModel == model,
              onTap: () => controller.setHouseholdModel(model),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text('Monatliches Lebensmittelbudget', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          '${draft.monthlyBudget.round()} € / Monat',
          style: theme.textTheme.headlineMedium
              ?.copyWith(color: AppColors.primaryAccent, fontSize: 28),
        ),
        Slider(
          value: draft.monthlyBudget,
          min: 100,
          max: 2000,
          divisions: 190,
          label: '${draft.monthlyBudget.round()} €',
          onChanged: controller.setMonthlyBudget,
        ),
      ],
    );
  }
}

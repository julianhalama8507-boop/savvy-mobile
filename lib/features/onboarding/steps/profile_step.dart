import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

/// SPEC-011C: this step is dietary preference only. It previously also
/// hosted a calorie-goal slider that derived a fixed 30/40/30 macro split
/// client-side (`MacroPreview.fromCalorieGoal`) — that number was never
/// sent to or read from the backend and directly contradicted the
/// `nutrition_baseline_requirements` rule that the backend, never Flutter,
/// calculates nutrition. The real calorie/macro goal lives in
/// [NutritionBaselineStep], driven entirely by
/// `POST /users/me/nutrition-baseline/calculate`.
///
/// Persisted via `PUT /users/me/dietary-profile` when the user taps
/// "Weiter" (see `OnboardingFlowController._persistCurrentStepIfNeeded`).
///
/// SPEC-011C correction pass (CTO review, finding 3): [DietaryPreference]
/// has no default any more — the step starts with nothing selected, and
/// "Weiter" stays disabled (`OnboardingDraft.dietaryPreferenceValid`)
/// until the user actually taps one of the tiles below. `none` ("Alles")
/// is a real, deliberate choice a user can make, not a fallback value the
/// app picks for them.
class ProfileStep extends ConsumerWidget {
  const ProfileStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return OnboardingStepScaffold(
      title: 'Deine Ernährung',
      subtitle: 'Damit Rezeptvorschläge zu deiner Ernährungsweise passen.',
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
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

/// SPEC-011B Phase 3 -- "Wie lebst du?" + "Wie viel fuer Essen?" in one
/// screen, reframed as two clear moments rather than a form dump. Still
/// exactly [OnboardingStep.setup] on the backend -- same three fields
/// (`household_name`, `household_model`, `monthly_budget`), same wire
/// format. The two-tier household chooser (Alleine / Mit anderen -> Paar /
/// WG) is presentation-only: it maps cleanly onto the existing
/// [HouseholdModel] enum without inventing a new one.
class SetupStep extends ConsumerWidget {
  const SetupStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);
    final livesWithOthers = draft.householdModel != HouseholdModel.single;
    // POL-57: `monthlyBudget` is now nullable (no fake 400 default) — this
    // is a display-only starting position for a user who hasn't touched the
    // slider yet. It is never written to `OnboardingDraft` on its own;
    // `setMonthlyBudget` only fires from a real user drag.
    final displayedBudget = draft.monthlyBudget ?? 400;

    return OnboardingStepScaffold(
      title: 'Dein Haushalt',
      subtitle: 'Damit Budget und Vorräte für die richtige Anzahl Menschen passen.',
      children: [
        Text('Wie lebst du?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SpringSelectionTile(
                label: 'Alleine',
                selected: !livesWithOthers,
                onTap: () => controller.setHouseholdModel(HouseholdModel.single),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SpringSelectionTile(
                label: 'Mit anderen',
                selected: livesWithOthers,
                // Only sets a fresh default the first time -- re-tapping an
                // already-selected group must not silently reset an
                // existing Paar/WG choice back to Paar.
                onTap: livesWithOthers
                    ? () {}
                    : () => controller.setHouseholdModel(HouseholdModel.pair),
              ),
            ),
          ],
        ),
        AnimatedSize(
          duration: Motion.standard,
          curve: Motion.standardCurve,
          alignment: Alignment.topCenter,
          child: !livesWithOthers
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: SpringSelectionTile(
                          label: HouseholdModel.pair.label,
                          subtitle: HouseholdModel.pair.subtitle,
                          selected: draft.householdModel == HouseholdModel.pair,
                          onTap: () => controller.setHouseholdModel(HouseholdModel.pair),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SpringSelectionTile(
                          label: HouseholdModel.wg.label,
                          subtitle: HouseholdModel.wg.subtitle,
                          selected: draft.householdModel == HouseholdModel.wg,
                          onTap: () => controller.setHouseholdModel(HouseholdModel.wg),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 22),
        Text('Wie soll dein Haushalt heißen?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        TextFormField(
          initialValue: draft.householdName,
          onChanged: controller.setHouseholdName,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            hintText: 'z. B. Familie Weber',
            prefixIcon: Icon(Icons.badge_outlined),
          ),
        ),
        const SizedBox(height: 28),
        Text('Wie viel möchtest du monatlich für Essen ausgeben?',
            style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          draft.monthlyBudget == null
              ? 'Noch nicht festgelegt'
              : '${displayedBudget.round()} € / Monat',
          style: theme.textTheme.headlineMedium
              ?.copyWith(color: AppColors.primaryAccent, fontSize: 28),
        ),
        Slider(
          value: displayedBudget,
          min: 100,
          max: 2000,
          divisions: 190,
          label: '${displayedBudget.round()} €',
          onChanged: controller.setMonthlyBudget,
          onChangeEnd: (_) => HapticFeedback.selectionClick(),
        ),
        _DerivedBudgetRow(monthly: displayedBudget),
      ],
    );
  }
}

/// Presentation-only weekly/daily derivation of the monthly budget -- never
/// persisted, never a second budget state. Only `monthly_budget` is ever
/// sent to the backend (`OnboardingDraft.toJson`); this row is arithmetic
/// on the same value the slider already controls.
class _DerivedBudgetRow extends StatelessWidget {
  const _DerivedBudgetRow({required this.monthly});

  final double monthly;

  @override
  Widget build(BuildContext context) {
    final weekly = monthly / 4.345; // avg. weeks per month
    final daily = monthly / 30;

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _DerivedValue(label: 'PRO WOCHE', value: weekly),
          Container(width: 1, height: 28, color: AppColors.border),
          _DerivedValue(label: 'PRO TAG', value: daily),
        ],
      ),
    );
  }
}

class _DerivedValue extends StatelessWidget {
  const _DerivedValue({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        AnimatedSwitcher(
          duration: Motion.fast,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween(begin: 0.9, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: Text(
            '≈ ${value.round()} €',
            key: ValueKey(value.round()),
            style: theme.textTheme.titleMedium
                ?.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 2),
        Text(label,
            style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

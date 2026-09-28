import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 2, Companion Choice.
///
/// Character PRESENTATION only, never gender or identity — the four
/// [CharacterVariant] values are exactly the canonical names the backend
/// already recognizes, shown as plain, premium, un-illustrated cards. No
/// approved character art asset exists yet for this phase (and Rive
/// integration is explicitly out of scope here), so each tile is a
/// reserved, neutral presentation stage rather than a fabricated
/// illustration or an emoji stand-in.
class CompanionChoiceScreen extends ConsumerWidget {
  const CompanionChoiceScreen({super.key});

  static const _options = [
    (CharacterVariant.neutral, 'Neutral'),
    (CharacterVariant.poldi, 'Poldi'),
    (CharacterVariant.polina, 'Polina'),
    (CharacterVariant.diverse, 'Vielfältig'),
  ];

  Future<void> _choose(WidgetRef ref, CharacterVariant variant) async {
    await ref
        .read(onboardingFlowProvider.notifier)
        .setCharacterVariant(variant);
    final flow = ref.read(onboardingFlowProvider);
    if (flow.draft.characterVariant == variant) {
      ref
          .read(premiumOnboardingStageProvider.notifier)
          .goTo(PremiumOnboardingStage.primaryGoal);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final selected = flow.draft.characterVariant;
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 0,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PremiumStageHeader(
              title: 'Wer begleitet dich?',
              subtitle:
                  'Eine reine Stil-Wahl — kein Geschlecht, keine Identität.',
            ),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: Spacing.sm,
              crossAxisSpacing: Spacing.sm,
              childAspectRatio: 0.9,
              children: [
                for (final (variant, label) in _options)
                  _CompanionCard(
                    label: label,
                    selected: selected == variant,
                    busy: flow.isAdvancing,
                    onTap: () => _choose(ref, variant),
                  ),
              ],
            ),
            if (flow.stepError != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                flow.stepError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CompanionCard extends StatelessWidget {
  const _CompanionCard({
    required this.label,
    required this.selected,
    required this.busy,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color:
          selected
              ? AppColors.calibrationGlow.withValues(alpha: 0.12)
              : AppColors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(Corners.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(Corners.lg),
        onTap: busy ? null : onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Corners.lg),
            border: Border.all(
              color:
                  selected
                      ? AppColors.calibrationGlow
                      : AppColors.polarCardBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Reserved, un-illustrated presentation stage — no character
              // art asset is approved yet; a plain glowing ring stands in
              // rather than an emoji or fabricated artwork.
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color:
                        selected
                            ? AppColors.calibrationGlow
                            : AppColors.textMuted,
                    width: 2,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(label, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// POL-57 Phase 5 — Screen 3, Primary Goal. Copy is EXACT, per the
/// approved contract — never rewritten.
class PrimaryGoalScreen extends ConsumerWidget {
  const PrimaryGoalScreen({super.key});

  static const _options = [
    (PrimaryGoal.reduceMentalLoad, 'Ich habe zu viel im Kopf.'),
    (PrimaryGoal.eatBetter, 'Ich will besser essen.'),
    (PrimaryGoal.shopSmarter, 'Einkaufen überfordert mich.'),
    (PrimaryGoal.reduceWaste, 'Ich will weniger verschwenden und sparen.'),
  ];

  Future<void> _choose(WidgetRef ref, PrimaryGoal goal) async {
    await ref.read(onboardingFlowProvider.notifier).setPrimaryGoal(goal);
    final flow = ref.read(onboardingFlowProvider);
    if (flow.draft.primaryGoal == goal) {
      ref
          .read(premiumOnboardingStageProvider.notifier)
          .goTo(PremiumOnboardingStage.householdReality);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final selected = flow.draft.primaryGoal;
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 1,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Was beschäftigt dich am meisten?',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            for (final (goal, label) in _options)
              PremiumChoiceTile(
                title: label,
                selected: selected == goal,
                enabled: !flow.isAdvancing,
                onTap: () => _choose(ref, goal),
              ),
            if (flow.stepError != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                flow.stepError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

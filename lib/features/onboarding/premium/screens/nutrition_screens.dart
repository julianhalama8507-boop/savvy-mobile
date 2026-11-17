import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 9, Nutrition Gate. Strict two-way branch: `true`
/// enters the conditional subflow below; `false` skips it entirely and
/// moves straight to Inventory Genesis. `null` (unanswered) never advances
/// on its own — this screen simply stays shown until the user taps one of
/// the two explicit options.
class NutritionGateScreen extends ConsumerWidget {
  const NutritionGateScreen({super.key});

  Future<void> _choose(WidgetRef ref, bool enabled) async {
    await ref
        .read(onboardingFlowProvider.notifier)
        .setNutritionPersonalizationEnabled(enabled);
    final flow = ref.read(onboardingFlowProvider);
    if (flow.draft.nutritionPersonalizationEnabled != enabled) return;
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(
          enabled
              ? PremiumOnboardingStage.bodyProfile
              : PremiumOnboardingStage.inventoryGenesis,
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 5,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Willst du ein persönliches Kalorienziel?',
              subtitle:
                  'Ohne deine Angaben kennt POLAWARE noch kein persönliches '
                  'Kalorienziel für dich — das holst du jederzeit später nach.',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            FilledButton(
              onPressed: flow.isAdvancing ? null : () => _choose(ref, true),
              child: const Text('Ja, personalisieren'),
            ),
            const SizedBox(height: Spacing.sm),
            OutlinedButton(
              onPressed: flow.isAdvancing ? null : () => _choose(ref, false),
              child: const Text('Noch nicht'),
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

/// Conditional subflow, part 1 — body-profile inputs, reusing the existing
/// canonical setters/bounds (`OnboardingFlowController.setAge` etc.,
/// `BodyProfileBounds`) exactly as the former V1 `BodyProfileStep` did. No
/// formula lives here — this only collects and persists the backend
/// calculator's real inputs.
class BodyProfileScreen extends ConsumerStatefulWidget {
  const BodyProfileScreen({super.key});

  @override
  ConsumerState<BodyProfileScreen> createState() => _BodyProfileScreenState();
}

class _BodyProfileScreenState extends ConsumerState<BodyProfileScreen> {
  late final TextEditingController _age;
  late final TextEditingController _height;
  late final TextEditingController _weight;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(onboardingFlowProvider).draft;
    _age = TextEditingController(text: draft.age?.toString() ?? '');
    _height = TextEditingController(text: draft.heightCm?.toString() ?? '');
    _weight = TextEditingController(text: draft.weightKg?.toString() ?? '');
  }

  @override
  void dispose() {
    _age.dispose();
    _height.dispose();
    _weight.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final controller = ref.read(onboardingFlowProvider.notifier);
    final ok = await controller.commitBodyProfileIfNeeded();
    if (!mounted || !ok) return;
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.nutritionBaseline);
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(onboardingFlowProvider);
    final draft = flow.draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 5,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Dein Körperprofil',
              subtitle: 'Nur für dein persönliches Kalorienziel.',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            TextField(
              controller: _age,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Alter'),
              onChanged: (v) => controller.setAge(int.tryParse(v)),
            ),
            const SizedBox(height: Spacing.sm),
            TextField(
              controller: _height,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Größe (cm)'),
              onChanged:
                  (v) => controller.setHeightCm(
                    double.tryParse(v.replaceAll(',', '.')),
                  ),
            ),
            const SizedBox(height: Spacing.sm),
            TextField(
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Gewicht (kg)'),
              onChanged:
                  (v) => controller.setWeightKg(
                    double.tryParse(v.replaceAll(',', '.')),
                  ),
            ),
            const SizedBox(height: Spacing.md),
            for (final level in ActivityLevel.values)
              PremiumChoiceTile(
                title: level.label,
                subtitle: level.subtitle,
                selected: draft.activityLevel == level,
                onTap: () => controller.setActivityLevel(level),
              ),
            const SizedBox(height: Spacing.md),
            Text('Für die Kalorienberechnung', style: theme.textTheme.titleSmall),
            const SizedBox(height: Spacing.xs),
            Text(
              'Wird nur für deine Kalorienberechnung verwendet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: Spacing.sm),
            for (final sex in CalculationSex.values)
              PremiumChoiceTile(
                title: sex.label,
                selected: draft.calculationSex == sex,
                onTap: () => controller.setCalculationSex(sex),
              ),
            const SizedBox(height: Spacing.md),
            FilledButton(
              onPressed:
                  (!draft.bodyProfileValid || flow.isAdvancing)
                      ? null
                      : _submit,
              child:
                  flow.isAdvancing
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                      : const Text('Weiter'),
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

/// Conditional subflow, part 2 — goal + calculate + confirm. The backend
/// remains the sole source of the actual numbers throughout: this screen
/// only ever displays exactly what
/// [OnboardingFlowController.calculateBaseline]/[OnboardingFlowController
/// .confirmBaseline] returned.
class NutritionBaselineScreen extends ConsumerWidget {
  const NutritionBaselineScreen({super.key});

  Future<void> _confirm(WidgetRef ref) async {
    await ref.read(onboardingFlowProvider.notifier).confirmBaseline();
    final flow = ref.read(onboardingFlowProvider);
    if (flow.draft.confirmedBaseline == null) return;
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.inventoryGenesis);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final draft = flow.draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);
    final preview = draft.baselinePreview;

    return PremiumOnboardingScaffold(
      stageIndex: 5,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Dein Ernährungsziel',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            for (final goal in GoalType.values)
              PremiumChoiceTile(
                title: goal.label,
                subtitle: goal.subtitle,
                selected: draft.goalType == goal,
                onTap: () => controller.setGoalType(goal),
              ),
            if (draft.goalNeedsRate) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                'Tempo (kg/Woche): '
                '${draft.weightChangeRateKgPerWeek?.toStringAsFixed(2) ?? '–'}',
                style: theme.textTheme.bodyMedium,
              ),
              Slider(
                value: draft.weightChangeRateKgPerWeek ?? 0,
                min: BodyProfileBounds.minWeightChangeRateKgPerWeek,
                max: BodyProfileBounds.maxWeightChangeRateKgPerWeek,
                onChanged: controller.setWeightChangeRate,
              ),
            ],
            const SizedBox(height: Spacing.md),
            if (preview == null)
              FilledButton(
                onPressed:
                    (!draft.goalInputValid || flow.isCalculatingBaseline)
                        ? null
                        : controller.calculateBaseline,
                child:
                    flow.isCalculatingBaseline
                        ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        )
                        : const Text('Berechnen'),
              )
            else ...[
              // POL-57 pre-beta pass — "Dein Kalorienziel": the displayed
              // number is `preview.dailyCalories + calorieAdjustmentKcal`,
              // pure local display arithmetic (not a macro formula). The
              // backend recalculates and persists the real target/macros
              // for that adjusted figure only once the user taps
              // "Bestätigen" — this screen never invents or shows macros
              // for a figure the backend hasn't actually confirmed yet.
              Text(
                'Dein Kalorienziel',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: Spacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 24),
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(Corners.md),
                  border: Border.all(color: AppColors.polarCardBorder),
                ),
                child: Column(
                  children: [
                    Text(
                      '${preview.dailyCalories + draft.calorieAdjustmentKcal} kcal',
                      style: theme.textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: Spacing.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        OutlinedButton(
                          onPressed:
                              flow.isConfirmingBaseline
                                  ? null
                                  : () => controller.adjustCalorieTarget(-50),
                          child: const Text('-50'),
                        ),
                        const SizedBox(width: Spacing.md),
                        OutlinedButton(
                          onPressed:
                              flow.isConfirmingBaseline
                                  ? null
                                  : () => controller.adjustCalorieTarget(50),
                          child: const Text('+50'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Spacing.md),
              FilledButton(
                onPressed:
                    flow.isConfirmingBaseline ? null : () => _confirm(ref),
                child:
                    flow.isConfirmingBaseline
                        ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        )
                        : const Text('Bestätigen'),
              ),
            ],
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

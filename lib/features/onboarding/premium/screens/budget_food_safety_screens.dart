import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 5, Monthly Food Budget.
///
/// No preset amount buttons: no existing product/code documentation
/// defines approved preset values, and inventing arbitrary ones is exactly
/// what the approved contract forbids — see [OnboardingDraft.monthlyBudget]
/// 's doc comment ("no `?? 400` fallback... never invent"). A skip commits
/// a genuine `null`, never a fabricated figure.
class BudgetScreen extends ConsumerStatefulWidget {
  const BudgetScreen({super.key});

  @override
  ConsumerState<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends ConsumerState<BudgetScreen> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _advance() async {
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.foodMode);
  }

  Future<void> _skip() async {
    final controller = ref.read(onboardingFlowProvider.notifier);
    controller.setMonthlyBudget(null);
    controller.markBudgetStepAnswered();
    await controller.commitBudgetIfNeeded();
    if (!mounted) return;
    await _advance();
  }

  Future<void> _submit() async {
    final raw = _controller.text.trim().replaceAll(',', '.');
    final value = double.tryParse(raw);
    final controller = ref.read(onboardingFlowProvider.notifier);
    controller.setMonthlyBudget(value);
    controller.markBudgetStepAnswered();
    final ok = await controller.commitBudgetIfNeeded();
    if (!mounted || !ok) return;
    await _advance();
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(onboardingFlowProvider);
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 3,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Dein monatliches Essensbudget',
              subtitle: 'Optional — du kannst das jederzeit später anpassen.',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            TextField(
              controller: _controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: theme.textTheme.headlineSmall,
              decoration: const InputDecoration(
                prefixText: '€ ',
                hintText: '0',
              ),
            ),
            const SizedBox(height: Spacing.lg),
            FilledButton(
              onPressed: flow.isAdvancing ? null : _submit,
              child:
                  flow.isAdvancing
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                      : const Text('Weiter'),
            ),
            const SizedBox(height: Spacing.sm),
            TextButton(
              onPressed: flow.isAdvancing ? null : _skip,
              child: const Text('Noch nicht festlegen'),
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

/// POL-57 Phase 5 — Screen 6, Food Mode. Purely local until the Safety
/// screen's combined commit — see
/// [OnboardingFlowController.commitDietaryProfileIfNeeded]. No default:
/// the screen shows no pre-selected tile until the user actually taps one.
class FoodModeScreen extends ConsumerWidget {
  const FoodModeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flow = ref.watch(onboardingFlowProvider);
    final selected = flow.draft.dietaryPreference;

    return PremiumOnboardingScaffold(
      stageIndex: 4,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Wie isst du?',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            for (final pref in DietaryPreference.values)
              PremiumChoiceTile(
                title: pref.label,
                subtitle: pref.subtitle,
                selected: selected == pref,
                onTap: () {
                  ref
                      .read(onboardingFlowProvider.notifier)
                      .setDietaryPreference(pref);
                  ref
                      .read(premiumOnboardingStageProvider.notifier)
                      .goTo(PremiumOnboardingStage.safety);
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// POL-57 Phase 5 — Screen 7, Safety. Hard exclusions only (allergies /
/// intolerances) — the SAME canonical `restrictions` field Food Mode's
/// `dietary_preference` is persisted alongside, never a second store. An
/// explicit "Keine" commits a genuinely empty list.
class SafetyScreen extends ConsumerStatefulWidget {
  const SafetyScreen({super.key});

  @override
  ConsumerState<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends ConsumerState<SafetyScreen> {
  final _entryController = TextEditingController();

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  void _addEntry() {
    final text = _entryController.text.trim();
    if (text.isEmpty) return;
    final flowController = ref.read(onboardingFlowProvider.notifier);
    final current = ref.read(onboardingFlowProvider).draft.restrictions;
    flowController.setRestrictions([...current, text]);
    _entryController.clear();
  }

  void _removeEntry(String value) {
    final flowController = ref.read(onboardingFlowProvider.notifier);
    final current = ref.read(onboardingFlowProvider).draft.restrictions;
    flowController.setRestrictions(current.where((r) => r != value).toList());
  }

  Future<void> _commitAndAdvance() async {
    final ok =
        await ref
            .read(onboardingFlowProvider.notifier)
            .commitDietaryProfileIfNeeded();
    if (!mounted || !ok) return;
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.nutritionGate);
  }

  Future<void> _none() async {
    ref.read(onboardingFlowProvider.notifier).setRestrictions(const []);
    await _commitAndAdvance();
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(onboardingFlowProvider);
    final theme = Theme.of(context);
    final restrictions = flow.draft.restrictions;

    return PremiumOnboardingScaffold(
      stageIndex: 4,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Allergien & Unverträglichkeiten',
              subtitle: 'Damit POLAWARE dir nie etwas Unpassendes vorschlägt.',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            OutlinedButton(
              onPressed: flow.isAdvancing ? null : _none,
              child: const Text('Keine'),
            ),
            const SizedBox(height: Spacing.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _entryController,
                    decoration: const InputDecoration(
                      labelText: 'Allergie oder Unverträglichkeit',
                    ),
                    onSubmitted: (_) => _addEntry(),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                IconButton(
                  onPressed: _addEntry,
                  icon: const Icon(Icons.add_circle_rounded),
                ),
              ],
            ),
            if (restrictions.isNotEmpty) ...[
              const SizedBox(height: Spacing.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in restrictions)
                    Chip(
                      label: Text(entry),
                      onDeleted: () => _removeEntry(entry),
                    ),
                ],
              ),
            ],
            const SizedBox(height: Spacing.lg),
            FilledButton(
              onPressed: flow.isAdvancing ? null : _commitAndAdvance,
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

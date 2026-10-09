import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/animation_system.dart';
import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../auth/state/session_controller.dart';
import '../../../availability/state/availability_controller.dart';
import '../../../shopping/reserve_profiles_screen.dart';
import '../../../today/data/today_repository.dart';
import '../../../today/models/today_models.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../../../preauth/widgets/polar_background.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// Display-only German labels — [PrimaryGoal]/[CharacterVariant] carry
/// only their canonical `apiValue` (deliberately, to stay a plain mirror
/// of the backend enum); this stays local to the one summary screen that
/// needs prose labels rather than becoming a third place these enums are
/// described.
String _primaryGoalLabel(PrimaryGoal goal) => switch (goal) {
  PrimaryGoal.reduceMentalLoad => 'Weniger im Kopf behalten',
  PrimaryGoal.eatBetter => 'Besser essen',
  PrimaryGoal.shopSmarter => 'Smarter einkaufen',
  PrimaryGoal.reduceWaste => 'Weniger verschwenden',
};

String _characterLabel(CharacterVariant variant) => switch (variant) {
  CharacterVariant.neutral => 'Neutral',
  CharacterVariant.poldi => 'Poldi',
  CharacterVariant.polina => 'Polina',
  CharacterVariant.diverse => 'Vielfältig',
};

/// POL-57 Phase 5 — Screen 11, First Personalized Proof.
///
/// NOT another questionnaire: fetches the REAL, already-existing,
/// cross-domain Next Best Action (`TodayRepository.fetchToday` — the exact
/// same deterministic decision Today itself renders) and shows exactly
/// that ONE next step. Nothing here ranks, fabricates, or reorders
/// anything — if the backend has no eligible candidate, this degrades
/// HONESTLY to one real, goal-appropriate setup action rather than
/// inventing a recommendation.
class FirstProofScreen extends ConsumerStatefulWidget {
  const FirstProofScreen({super.key});

  @override
  ConsumerState<FirstProofScreen> createState() => _FirstProofScreenState();
}

class _FirstProofScreenState extends ConsumerState<FirstProofScreen> {
  late final Future<TodayResponse?> _future = _load();

  Future<TodayResponse?> _load() async {
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      return await ref.read(todayRepositoryProvider).fetchToday(workspaceId);
    } catch (_) {
      // Best-effort preview only — a failure here must never block
      // onboarding; the honest degraded fallback below covers it.
      return null;
    }
  }

  String _fallbackText(PrimaryGoal? goal, bool hasInventoryKnowledge) {
    switch (goal) {
      case PrimaryGoal.reduceMentalLoad:
        return 'Sobald du loslegst, übernimmt POLAWARE die erste Entscheidung für dich.';
      case PrimaryGoal.eatBetter:
        return 'Deine erste Mahlzeit erscheint, sobald dein Tag beginnt.';
      case PrimaryGoal.shopSmarter:
        return 'Deine erste Einkaufsübersicht baut sich mit der Zeit auf.';
      case PrimaryGoal.reduceWaste:
        return hasInventoryKnowledge
            ? 'POLAWARE behält deinen Kühlschrank im Blick, sobald genug bekannt ist.'
            : 'Füge deinen ersten Kühlschrank-Artikel hinzu, damit POLAWARE '
                'Ablaufdaten im Blick behalten kann.';
      case null:
        return 'Los geht\'s — dein Tag füllt sich, sobald du startest.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final eligibility =
        ref.read(onboardingFlowProvider.notifier).firstProofEligibility;

    return PremiumOnboardingScaffold(
      stageIndex: 8,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(title: 'Dein erster Schritt'),
            FutureBuilder<TodayResponse?>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  );
                }
                final action = snapshot.data?.nextBestAction;
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(Corners.lg),
                    border: Border.all(color: AppColors.polarCardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        action?.title ?? 'Bereit für deinen ersten Tag',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        action?.reason ??
                            _fallbackText(
                              eligibility.primaryGoal,
                              eligibility.hasInventoryKnowledge,
                            ),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: Spacing.lg),
            FilledButton(
              onPressed:
                  () => ref
                      .read(premiumOnboardingStageProvider.notifier)
                      .goTo(PremiumOnboardingStage.shoppingContinuation),
              child: const Text('Weiter'),
            ),
          ],
        ),
      ),
    );
  }
}

/// POL-57 Phase 5 — Screen 12, Shopping Continuation. Optional, never
/// blocks completion. Links to the existing, stable `ReserveProfilesScreen`
/// rather than rebuilding any of it here.
class ShoppingContinuationScreen extends ConsumerWidget {
  const ShoppingContinuationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return PremiumOnboardingScaffold(
      stageIndex: 8,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PremiumStageHeader(title: 'Dinge, die nie ausgehen sollen'),
            Text(
              'Lege Mindestbestände für Dinge wie Milch oder Klopapier fest — '
              'optional, jederzeit später möglich.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: Spacing.lg),
            OutlinedButton(
              onPressed:
                  () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ReserveProfilesScreen(),
                    ),
                  ),
              child: const Text('Einrichten'),
            ),
            const SizedBox(height: Spacing.sm),
            FilledButton(
              onPressed:
                  () => ref
                      .read(premiumOnboardingStageProvider.notifier)
                      .goTo(PremiumOnboardingStage.calendarOptional),
              child: const Text('Weiter'),
            ),
          ],
        ),
      ),
    );
  }
}

/// POL-57 Phase 5 — Screen 13, Calendar Optional. Only ever shows the OS
/// permission dialog if the user explicitly taps "Kalender verbinden" —
/// reuses the existing, mature [AvailabilityController.connect] rather
/// than talking to a calendar adapter directly.
class CalendarOptionalScreen extends ConsumerWidget {
  const CalendarOptionalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return PremiumOnboardingScaffold(
      stageIndex: 8,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PremiumStageHeader(title: 'Kalender verbinden?'),
            Text(
              kIsWeb
                  ? 'Die Kalender-Rücksichtnahme liest den Kalender deines '
                      'Geräts und ist deshalb nur in der POLAWARE-App für '
                      'iOS und Android verfügbar.'
                  : 'POLAWARE kann Rücksicht auf volle Tage nehmen — nur lesend, '
                      'nie ohne deine Zustimmung.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: Spacing.lg),
            if (!kIsWeb) ...[
              FilledButton(
                onPressed: () async {
                  await ref
                      .read(availabilityControllerProvider.notifier)
                      .connect();
                  if (!context.mounted) return;
                  ref
                      .read(premiumOnboardingStageProvider.notifier)
                      .goTo(PremiumOnboardingStage.ready);
                },
                child: const Text('Kalender verbinden'),
              ),
              const SizedBox(height: Spacing.sm),
              TextButton(
                onPressed:
                    () => ref
                        .read(premiumOnboardingStageProvider.notifier)
                        .goTo(PremiumOnboardingStage.ready),
                child: const Text('Später'),
              ),
            ] else
              FilledButton(
                onPressed:
                    () => ref
                        .read(premiumOnboardingStageProvider.notifier)
                        .goTo(PremiumOnboardingStage.ready),
                child: const Text('Weiter'),
              ),
          ],
        ),
      ),
    );
  }
}

/// POL-57 Phase 5 — Screen 14, Ready. Real persistence/finalization only —
/// calls the existing server-authoritative
/// [OnboardingFlowController.finish] on the CTA, then waits for [AppGate]
/// to declaratively reveal `RootShell` once `onboardingStatusProvider`
/// actually flips — never a manual navigation.
class PremiumReadyScreen extends ConsumerWidget {
  const PremiumReadyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final flow = ref.watch(onboardingFlowProvider);
    final draft = flow.draft;
    final session = ref.watch(sessionControllerProvider).valueOrNull;
    final name = session?.displayName ?? '';

    // The backend refused the completion for lack of a real inventory item:
    // bring the user back to the Inventory step instead of leaving them stuck.
    ref.listen<bool>(
      onboardingFlowProvider.select((s) => s.submitNeedsInventory),
      (previous, needs) {
        if (needs) {
          ref
              .read(premiumOnboardingStageProvider.notifier)
              .goTo(PremiumOnboardingStage.inventoryGenesis);
        }
      },
    );

    final rows = <String>[
      if (draft.characterVariant != null)
        'Begleitung: ${_characterLabel(draft.characterVariant!)}',
      if (draft.primaryGoal != null)
        'Ziel: ${_primaryGoalLabel(draft.primaryGoal!)}',
      if (draft.dietaryPreference != null)
        'Ernährung: ${draft.dietaryPreference!.label}',
      draft.monthlyBudget != null
          ? 'Budget: ${draft.monthlyBudget!.round()} € / Monat'
          : 'Budget: noch nicht festgelegt',
      if (draft.confirmedBaseline != null)
        'Kalorienziel: ${draft.confirmedBaseline!.dailyCalories} kcal',
    ];

    return PremiumOnboardingScaffold(
      stageIndex: 8,
      stageCount: 9,
      intensity: PolarWorldIntensity.rich,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'POLAWARE ist bereit, $name.',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Spacing.lg),
            ...List.generate(rows.length, (i) {
              return AppearFadeSlide(
                delay: Duration(milliseconds: 300 + i * 400),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: Text(rows[i], style: theme.textTheme.bodyMedium),
                ),
              );
            }),
            const SizedBox(height: Spacing.lg),
            FilledButton(
              onPressed:
                  flow.isSubmitting
                      ? null
                      : () =>
                          ref.read(onboardingFlowProvider.notifier).finish(),
              child:
                  flow.isSubmitting
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                      : const Text('Bereit? Dann legen wir los.'),
            ),
            if (flow.submitError != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                flow.submitError!,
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

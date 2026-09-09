import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import 'models/today_models.dart';
import 'state/today_controller.dart';
import 'widgets/budget_inventory_chart.dart';
import 'widgets/live_dashboard_tiles.dart';
import 'widgets/macro_donut_card.dart';
import 'widgets/next_best_action_card.dart';

/// The Today Experience — Savvy's Dashboard world (SPEC-003.1, refined by
/// SPEC-010, SPEC-016A).
///
/// SPEC-010 keeps the Dashboard a pure \"Today\" surface — no administration or
/// settings live here (Objective 1). Its Hero is the SPEC-016A Next Best
/// Action ([NextBestActionCard]) — the single deterministic, cross-domain
/// "what should I do first" the backend picked; the Nutrition hero
/// (calories / health) is the [MacroDonutCard] directly beneath it, carrying
/// the green nutrition accent. The screen is transparent so the shell's
/// interpolated Dashboard-purple background shows through during swipes.
class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayControllerProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: AsyncView<TodayResponse>(
          value: today,
          onRetry: () => ref.read(todayControllerProvider.notifier).refresh(),
          builder: (context, data) => WorldRefresh(
            world: SavvyWorld.dashboard,
            onRefresh: () =>
                ref.read(todayControllerProvider.notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                  Spacing.pageGutter, Spacing.md, Spacing.pageGutter, Spacing.xxl),
              children: [
                _CenteredHeader(date: data.date),
                const SizedBox(height: Spacing.lg),
                // Dashboard Hero — SPEC-016A's Next Best Action.
                AppearFadeSlide(
                  child: NextBestActionCard(
                    action: data.nextBestAction,
                    dayState: data.dayState,
                  ),
                ),
                const SizedBox(height: Spacing.md),
                // Nutrition Hero — calories / health, carrying the green accent.
                AppearFadeSlide(
                  delay: const Duration(milliseconds: 60),
                  child: MacroDonutCard(
                    macros: data.macros,
                    plan: data.plan,
                    // SPEC-012A: MealPlanItem.recipeId is now the real
                    // (UUID string) savvy.domain.recipes.Recipe id; the
                    // recommendation's own `Recipe.id` is a separate,
                    // still-unimplemented int-keyed concept (no recommendation
                    // engine exists yet — recommendation.recipe is always
                    // null in the current backend). Comparing as strings
                    // keeps this correct once either side becomes real,
                    // without assuming they share an id space.
                    recipeNameFor: (recipeId) =>
                        recipeId != null &&
                                recipeId ==
                                    data.recommendation.recipe?.id.toString()
                            ? data.recommendation.recipe?.name
                            : null,
                  ),
                ),
                const SizedBox(height: Spacing.md),
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: LiveExpiryTile()),
                    SizedBox(width: Spacing.md),
                    Expanded(child: LiveShoppingTile()),
                  ],
                ),
                const SizedBox(height: Spacing.md),
                const BudgetInventoryChartCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // SPEC-016A: the Magic Tap ("Eaten") / skip / reroll handlers that used
  // to live here were entirely wired to `data.recommendation.planId` —
  // the legacy, recipe-shaped slot the active backend has always returned
  // empty (see `today_models.dart`'s `Recommendation` docstring). They
  // were therefore already unreachable in production before this change
  // (every tap silently no-op'd on a null `planId`). `skip`/`reroll` are
  // gone for good — the backend never had those endpoints (see
  // `today_repository.dart`) and SPEC-016A's deterministic Next Best
  // Action has no candidate "pool" to reroll from. The Magic Tap itself
  // (`POST /meals/{ws}/{plan_id}/done`) remains a real, working backend
  // endpoint — `TodayController.markDone`/`TodayRepository.markMealDone`
  // are intentionally left in place — but wiring a real UI trigger for it
  // against `data.plan`'s actual `MealPlanItem` ids (instead of the dead
  // recommendation slot) is a separate, valuable follow-up outside
  // SPEC-016A's scope.
}

/// SPEC-003.1 harmonized header: app name, weekday and date perfectly
/// centered as one balanced, modern visual anchor.
class _CenteredHeader extends StatelessWidget {
  const _CenteredHeader({required this.date});

  final DateTime date;

  static const List<String> _weekdays = [
    'MONTAG', 'DIENSTAG', 'MITTWOCH', 'DONNERSTAG',
    'FREITAG', 'SAMSTAG', 'SONNTAG',
  ];
  static const List<String> _months = [
    'JAN', 'FEB', 'MÄR', 'APR', 'MAI', 'JUN',
    'JUL', 'AUG', 'SEP', 'OKT', 'NOV', 'DEZ',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ShaderMask(
          shaderCallback: (bounds) =>
              AppColors.accentGradient.createShader(bounds),
          child: Text(
            'POLAWARE',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 26,
              color: Colors.white,
              letterSpacing: -0.4,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _weekdays[date.weekday - 1],
          textAlign: TextAlign.center,
          style: theme.textTheme.labelMedium?.copyWith(letterSpacing: 1.6),
        ),
        const SizedBox(height: 2),
        Text(
          '${date.day}. ${_months[date.month - 1]} ${date.year}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: AppColors.textMuted, letterSpacing: 0.6),
        ),
      ],
    );
  }
}

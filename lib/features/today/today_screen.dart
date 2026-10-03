import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/nested_navigation.dart';
import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/observability/analytics.dart';
import '../../core/observability/analytics_events.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import 'models/today_models.dart';
import 'state/today_controller.dart';
import 'widgets/budget_inventory_chart.dart';
import 'widgets/live_dashboard_tiles.dart';
import 'widgets/macro_donut_card.dart';
import 'widgets/next_best_action_card.dart';
import 'widgets/planned_focus_card.dart';
import 'widgets/weekly_planner_entry_card.dart';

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
  void initState() {
    super.initState();
    // SPEC-028: fires once per screen mount, not per rebuild. Note this
    // world tab is kept alive by WorldShell's PageView + AutomaticKeepAlive
    // (see world_shell.dart) — so this fires once per app session per tab
    // mount, not once per tab revisit. A documented, deliberate limitation
    // rather than an inferred/guessed higher-frequency signal.
    analytics.capture(const TodayOpened());
  }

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
                // SPEC-025B: ephemeral context row — explicit, in-memory
                // only (see `TodayController._activeContext`), never a
                // saved preference. Shown unconditionally so the
                // affordance is discoverable even before any candidate is
                // affected by it.
                const _ContextChipRow(),
                const SizedBox(height: Spacing.sm),
                // SPEC-029A: purely a presentation cue, read straight off
                // the backend's own truthful `context_effects` — never a
                // client-computed guess, and never changes which action is
                // shown below (see `AvailabilityController` for how/when
                // `busy_active` gets here).
                if (data.nextBestAction?.contextEffects.contains('busy_active') ?? false) ...[
                  const _BusyBanner(),
                  const SizedBox(height: Spacing.sm),
                ],
                // A real planned meal leads: what, when, and the one next
                // action. Without one, the Next Best Action below is the hero.
                if (data.plannedFocus != null) ...[
                  AppearFadeSlide(
                    child: PlannedFocusCard(focus: data.plannedFocus!),
                  ),
                  const SizedBox(height: Spacing.md),
                ],
                // Dashboard Hero — SPEC-016A's Next Best Action. Skipped
                // only when it is the very same planned meal the focus card
                // above already presents (never two cards for one meal).
                if (!_focusCoversAction(data)) ...[
                  AppearFadeSlide(
                    child: NextBestActionCard(
                      action: data.nextBestAction,
                      dayState: data.dayState,
                      alternatives: data.alternatives,
                    ),
                  ),
                  const SizedBox(height: Spacing.md),
                ],
                // Nutrition Hero — calories / health, carrying the green accent.
                AppearFadeSlide(
                  delay: const Duration(milliseconds: 60),
                  child: MacroDonutCard(
                    macros: data.macros,
                    plan: data.plan,
                    onOpenNutrition: () => openNutritionScreen<void>(context),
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
                // Supporting intelligence: a short, one-shot entrance (max
                // 140 ms total stagger; none under reduced motion).
                const AppearFadeSlide(
                  delay: Duration(milliseconds: 100),
                  child: WeeklyPlannerEntryCard(),
                ),
                const SizedBox(height: Spacing.md),
                const AppearFadeSlide(
                  delay: Duration(milliseconds: 120),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: LiveExpiryTile()),
                      SizedBox(width: Spacing.md),
                      Expanded(child: LiveShoppingTile()),
                    ],
                  ),
                ),
                const SizedBox(height: Spacing.md),
                const AppearFadeSlide(
                  delay: Duration(milliseconds: 140),
                  child: BudgetInventoryChartCard(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static bool _focusCoversAction(TodayResponse data) {
    final action = data.nextBestAction;
    final focus = data.plannedFocus;
    return focus != null &&
        action != null &&
        action.type == NextBestActionType.plannedMeal &&
        action.action.planId == focus.mealId;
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

/// SPEC-025B: the ephemeral context toggle row — "Kein Kochen" /
/// "Unterwegs", reusing the app's standard pill pattern (see
/// `quick_add/quick_add_sheet.dart::_CategoryPill`). Both flags may
/// coexist; there is no precedence between them (see
/// `TodayController.toggleContext`). Deliberately NOT persisted anywhere
/// on this client — a fresh `ConsumerState`/provider instance (leaving and
/// reopening Today) always starts with both off.
class _ContextChipRow extends ConsumerStatefulWidget {
  const _ContextChipRow();

  @override
  ConsumerState<_ContextChipRow> createState() => _ContextChipRowState();
}

class _ContextChipRowState extends ConsumerState<_ContextChipRow> {
  // POL-57 P1B — which chip's toggle is currently in flight, if any (the
  // real loading feedback that was previously entirely missing: a tap
  // silently waited on the full Today re-fetch with no visible sign
  // anything was happening). Also used to block a second toggle from
  // firing mid-request.
  TodayContext? _pending;

  Future<void> _handleToggle(TodayContext ctx) async {
    if (_pending != null) return;
    setState(() => _pending = ctx);
    try {
      final unchanged = await ref
          .read(todayControllerProvider.notifier)
          .toggleContext(ctx);
      if (!mounted) return;
      // POL-57 P1B: a real fingerprint change is already visible via
      // NextBestActionCard's own AnimatedSwitcher — this message only
      // fires for the OTHER honest case: the toggle was received and
      // applied, but today's top recommendation genuinely didn't need to
      // change because of it. Never shown when there's no recommendation
      // to have considered at all (see toggleContext's docstring).
      if (unchanged) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Berücksichtigt für deine Empfehlung.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild trigger only — `activeContext` itself lives on the notifier
    // instance (never persisted, see its own docstring), and the notifier
    // reassigns `state` at the end of `toggleContext`, so watching the
    // provider's state is what makes the pill highlight update once the
    // refresh completes.
    ref.watch(todayControllerProvider);
    final active = ref.read(todayControllerProvider.notifier).activeContext;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: TodayContext.values
          .map(
            (ctx) => _ContextPill(
              label: ctx.label,
              selected: active.contains(ctx),
              loading: _pending == ctx,
              onTap: _pending == null ? () => _handleToggle(ctx) : null,
            ),
          )
          .toList(growable: false),
    );
  }
}

class _ContextPill extends StatelessWidget {
  const _ContextPill({
    required this.label,
    required this.selected,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            // POL-57 P1B: an "unmistakable" selected state — the tint/
            // border alone (unchanged below) could still read as ambiguous
            // at a glance, so a selected chip now also always shows a
            // leading check mark (below), never relying on color alone.
            color: selected
                ? AppColors.primaryAccent.withValues(alpha: 0.18)
                : AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AppColors.primaryAccent : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                ),
                const SizedBox(width: 6),
              ] else if (selected) ...[
                const Icon(Icons.check_rounded,
                    size: 14, color: AppColors.primaryAccent),
                const SizedBox(width: 4),
              ],
              // Flexible: at large text sizes on narrow screens the label wraps
              // inside the pill instead of overflowing the Row (nothing hidden).
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? AppColors.primaryAccent : AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// SPEC-029A: subtle, non-alarming presentation cue shown ONLY when the
/// backend's own `context_effects` truthfully reports `busy_active` for
/// the currently-shown recommendation (see `TodayScreen.build` above).
/// Deliberately never hides the card, never reranks, never disables the
/// action button below it — the recommendation itself is unchanged; this
/// is explanation only ("this is your next step when you're free"), never
/// a claim about duration, schedule fit, or free time.
class _BusyBanner extends StatelessWidget {
  const _BusyBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.event_busy_rounded, size: 16, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Du bist gerade beschäftigt. Das ist dein nächster Schritt, '
              'sobald du wieder frei bist.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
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

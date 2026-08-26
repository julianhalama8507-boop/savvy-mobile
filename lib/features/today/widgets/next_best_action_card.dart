import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../recipes/recipes_screen.dart';
import '../models/today_models.dart';
import '../state/today_controller.dart';

/// SPEC-016A — The Today hero: exactly ONE deterministic, explainable,
/// cross-domain Next Best Action, or a calm empty state.
///
/// Deliberately not "a meal recommendation" — it replaces the old,
/// recipe-only `ExpandableMealCard` in this hero position because a single
/// widget conditioned on several structurally different candidate types
/// (expiry / shopping shortfall / nutrition gap / SPEC-016B's
/// planned-meal) would become exactly the "conditional monster" the
/// approved SPEC-016 plan warns against; this widget stays focused on one
/// job: show the Top-1 fact and route to the right world on tap. No
/// ranking, no scoring, no reroll — the backend already picked the single
/// best candidate (or none); this widget never second-guesses that.
///
/// SPEC-020A: the card body/header tap still only ever navigates (never
/// mutates) — that rule from SPEC-016B stays exactly as it was. The ONE
/// exception is a separate, explicitly-labelled CTA that appears only for
/// `planned_meal`: "Als gegessen markieren" performs the real, canonical
/// Meal Completion mutation via the existing `TodayController.markDone` —
/// the same execution path the meal timeline already uses (see
/// `macro_donut_card.dart`). No new repository call, no new sync logic,
/// no duplicated business logic: this widget only decides WHEN to show
/// that button and calls the one existing command.
class NextBestActionCard extends ConsumerStatefulWidget {
  const NextBestActionCard({
    super.key,
    required this.action,
    required this.dayState,
  });

  final NextBestAction? action;

  /// `null` action is NOT the same fact as `dayState == 'DAY_COMPLETE'` —
  /// kept as a separate input so the empty state can tell them apart
  /// instead of implying the day is over just because nothing is urgent.
  final String dayState;

  @override
  ConsumerState<NextBestActionCard> createState() =>
      _NextBestActionCardState();
}

class _NextBestActionCardState extends ConsumerState<NextBestActionCard> {
  /// SPEC-020A: local, UX-only single-flight guard for the explicit
  /// `planned_meal` execution CTA — blocks a second tap while a completion
  /// request from THIS card is already in flight. This is not the
  /// correctness authority: the backend's own idempotent-replay guard (an
  /// already-`done` meal is a safe no-op) remains the real safety net; this
  /// boolean only prevents an avoidable duplicate request from this widget.
  bool _isCompleting = false;

  @override
  Widget build(BuildContext context) {
    final current = widget.action;
    if (current == null) {
      return _EmptyStateCard(dayComplete: widget.dayState == 'DAY_COMPLETE');
    }

    final world = SavvyWorld.forTab(_tabFor(current.action.destination));
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            world.accent.withValues(alpha: 0.16),
            AppColors.surface,
          ],
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          // SPEC-020A: unchanged — the whole-card/header tap is ALWAYS
          // navigation-only, for every type including `planned_meal`. It
          // must never call `markDone`; only the explicit CTA below may.
          onTap: () => _open(context, current),
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: world.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(_iconFor(current.type),
                          size: 18, color: world.accent),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _labelFor(current.type),
                        style: theme.textTheme.labelMedium
                            ?.copyWith(color: world.accent),
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: AppColors.textMuted),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  current.title,
                  style:
                      theme.textTheme.headlineMedium?.copyWith(fontSize: 22),
                ),
                if (current.reason.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    current.reason,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ],
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: current.type == NextBestActionType.plannedMeal
                      ? _buildCompleteMealButton(world, current)
                      : OutlinedButton(
                          onPressed: () => _open(context, current),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: world.accent,
                            side: BorderSide(
                                color: world.accent.withValues(alpha: 0.5)),
                          ),
                          child: const Text('Öffnen'),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// SPEC-020A: the explicit, intentional `planned_meal` execution CTA.
  /// Truthfully labelled — the canonical backend mutation marks the meal
  /// done, deducts Inventory (FEFO, servings-scaled), and logs the meal's
  /// calories, so the copy says exactly that ("Als gegessen markieren"),
  /// never wording like "cook"/"prepare" that would describe only part of
  /// what actually happens.
  ///
  /// Plan-id safety: a `planned_meal` candidate without a real,
  /// backend-provided `plan_id` is malformed/unexpected data — never
  /// invented, searched for by recipe/title, or inferred client-side. The
  /// button stays visible (so the card remains renderable) but disabled,
  /// so it can never fire a mutation with a missing/fabricated id.
  Widget _buildCompleteMealButton(SavvyWorld world, NextBestAction current) {
    final planId = current.action.planId;
    if (planId == null || planId.isEmpty) {
      return const FilledButton(
        onPressed: null,
        child: Text('Als gegessen markieren'),
      );
    }

    return FilledButton(
      onPressed: _isCompleting ? null : () => _completeMeal(planId),
      style: FilledButton.styleFrom(
        backgroundColor: world.accent,
        foregroundColor: Colors.white,
      ),
      child: _isCompleting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : const Text('Als gegessen markieren'),
    );
  }

  /// SPEC-020A: the ONLY execution path this widget is allowed to use —
  /// the existing canonical `TodayController.markDone`, which itself
  /// already calls the real Meal Completion endpoint and
  /// `syncAllDomains(ref)`. This method never mutates Today/Inventory/
  /// Shopping state directly, never removes the card locally, and never
  /// fabricates a next Next Best Action — the whole-system refresh already
  /// owned by `markDone` is solely responsible for Today recomputing and
  /// rendering whatever comes next (or the calm empty state).
  Future<void> _completeMeal(String planId) async {
    if (_isCompleting) return;
    setState(() => _isCompleting = true);
    try {
      final result =
          await ref.read(todayControllerProvider.notifier).markDone(planId);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Guten Appetit! ${result.loggedKcal.toStringAsFixed(0)} kcal geloggt.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Aktion fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(message),
            backgroundColor: AppColors.surfaceElevated),
      );
    } finally {
      if (mounted) setState(() => _isCompleting = false);
    }
  }

  void _open(BuildContext context, NextBestAction current) {
    HapticFeedback.selectionClick();
    // SPEC-016C: `recipes` has no bottom-nav tab to switch to — the Recipes
    // screen is only reachable by pushing it directly (see
    // `recipes_screen.dart`; `RecipesScreen` is not a `SavvyTab`). Navigation
    // only, never a MealPlanItem mutation — see SPEC-020A's `_completeMeal`
    // above for the one, separate, explicit path that does mutate.
    if (current.action.destination == NextBestActionDestination.recipes) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              RecipesScreen(highlightRecipeId: current.action.recipeId),
        ),
      );
      return;
    }
    ref
        .read(selectedTabProvider.notifier)
        .select(_tabFor(current.action.destination));
  }

  static SavvyTab _tabFor(NextBestActionDestination destination) =>
      switch (destination) {
        NextBestActionDestination.kitchen => SavvyTab.kitchen,
        NextBestActionDestination.shopping => SavvyTab.shopping,
        NextBestActionDestination.nutrition => SavvyTab.nutrition,
        // SPEC-016B: planned_meal routes back to Today's own meal
        // timeline — there is no separate "recipe" world to jump to.
        NextBestActionDestination.today => SavvyTab.today,
        // SPEC-016C: never actually used for tab-switching (see `_open`,
        // which intercepts `recipes` before calling this) — only reached
        // here for this card's accent-color lookup below. Kitchen is the
        // closest existing world to "cooking a recipe".
        NextBestActionDestination.recipes => SavvyTab.kitchen,
      };

  static IconData _iconFor(NextBestActionType type) => switch (type) {
        NextBestActionType.expiry => Icons.radar_rounded,
        NextBestActionType.shoppingShortfall => Icons.shopping_cart_rounded,
        NextBestActionType.nutritionGap => Icons.bolt_rounded,
        NextBestActionType.plannedMeal => Icons.soup_kitchen_rounded,
        NextBestActionType.recipeSuggestion => Icons.restaurant_menu_rounded,
      };

  static String _labelFor(NextBestActionType type) => switch (type) {
        NextBestActionType.expiry => 'LÄUFT AB',
        NextBestActionType.shoppingShortfall => 'FEHLT FÜR HEUTE',
        NextBestActionType.nutritionGap => 'NÄHRWERT',
        NextBestActionType.plannedMeal => 'BEREIT ZUM KOCHEN',
        NextBestActionType.recipeSuggestion => 'REZEPT-IDEE',
      };
}

/// Shown when there is no strong Next Best Action. Deliberately distinct
/// from "day complete" — most days have long empty-action stretches that
/// are simply fine, not finished.
class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({required this.dayComplete});

  final bool dayComplete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              dayComplete ? Icons.emoji_events_rounded : Icons.check_circle_outline_rounded,
              color: AppColors.success,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              dayComplete ? 'Tag abgeschlossen! 🎉' : 'Alles Wichtige ist im Blick.',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              dayComplete
                  ? 'Alle Mahlzeiten für heute sind erledigt.'
                  : 'Aktuell gibt es keine dringende Aufgabe.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

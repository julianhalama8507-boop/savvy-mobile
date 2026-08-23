import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/theme/app_colors.dart';
import '../../recipes/recipes_screen.dart';
import '../models/today_models.dart';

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
/// best candidate (or none); this widget never second-guesses that, and
/// never mutates state directly (SPEC-016B: even `planned_meal`'s tap
/// only navigates — the real "mark done" affordance lives in the meal
/// timeline, see `macro_donut_card.dart`).
class NextBestActionCard extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final current = action;
    if (current == null) {
      return _EmptyStateCard(dayComplete: dayState == 'DAY_COMPLETE');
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
          onTap: () => _open(context, ref, current),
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
                  child: OutlinedButton(
                    onPressed: () => _open(context, ref, current),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: world.accent,
                      side: BorderSide(color: world.accent.withValues(alpha: 0.5)),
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

  void _open(BuildContext context, WidgetRef ref, NextBestAction current) {
    HapticFeedback.selectionClick();
    // SPEC-016C: `recipes` has no bottom-nav tab to switch to — the Recipes
    // screen is only reachable by pushing it directly (see
    // `recipes_screen.dart`; `RecipesScreen` is not a `SavvyTab`). GET
    // /today stays read-only either way: this is navigation only, never a
    // MealPlanItem mutation.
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

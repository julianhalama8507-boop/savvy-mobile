import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/world_card_chrome.dart';
import '../../../../core/design/world_palette.dart';
import '../../../../core/theme/app_colors.dart';
import '../models/northstar_meal_models.dart';
import '../scheduling/meal_time_recommender.dart';
import '../state/northstar_meal_controller.dart';
import 'meal_date_strip.dart';
import 'meal_edit_sheet.dart';

String formatMealAmount(double value) {
  final text =
      value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return text.replaceAll('.', ',');
}

/// The amount shown next to an ingredient, or `null` when the backend says the
/// line is shown by NAME only (an authored spice: "Pfeffer", never
/// "Pfeffer 3 ml"). The decision is the backend's - never a guess from the name.
String? mealLineAmountText(MealLine line) =>
    line.showQuantity ? '${formatMealAmount(line.quantity)} ${line.unit}' : null;

/// The confirmed package behind an executable amount ("1 × 500 g · Bedarf
/// 450 g"), or `null` when no package was applied. Nothing is derived here:
/// count, size and the original demand all come from the backend snapshot.
String? mealLinePackageText(MealLine line) {
  if (!line.hasPackage || !line.showQuantity) return null;
  final package =
      '${line.packageCount} × ${formatMealAmount(line.packageSizeAmount!)} '
      '${line.packageSizeUnit}';
  final authored = line.authoredQuantity;
  if (authored == null || authored == line.quantity) return package;
  return '$package · Bedarf ${formatMealAmount(authored)} ${line.unit}';
}

/// The concrete meal decision: Breakfast / Lunch / Dinner in ONE card, a
/// concrete variant with concrete quantities, and the icon-only
/// Edit / Refresh / Done row.
///
/// With [fillHeight] the card fills the (bounded) World Card viewport and its
/// content scrolls inside it; without it the card sizes to its content.
class MealSurfaceCard extends StatelessWidget {
  const MealSurfaceCard({super.key, this.fillHeight = false});

  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    return WorldCardFrame(
      key: const Key('meal-surface-card'),
      accent: SavvyWorld.dashboard.accent,
      child: MealSurfaceBody(expanded: false, fillHeight: fillHeight),
    );
  }
}

/// Fullscreen is ONLY a layout expansion of the same card and state: it reads
/// the same controller and creates no second data source. There is no AppBar;
/// the collapse icon sits where the expand icon was.
class MealFullscreenScreen extends StatelessWidget {
  const MealFullscreenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WorldCardFullscreenPage(
      accent: SavvyWorld.dashboard.accent,
      child: const MealSurfaceBody(expanded: true, fillHeight: true),
    );
  }
}

Future<void> openMealFullscreen(BuildContext context) =>
    openWorldCardFullscreen<void>(
      context,
      routeName: 'nested/meal-fullscreen',
      world: SavvyWorld.dashboard,
      builder: (_) => const MealFullscreenScreen(),
    );

/// Below this body height (per unit of text scale) the slot selector scrolls
/// WITH the content instead of staying pinned above it. On a small phone at a
/// large accessibility text size the pinned header + selector alone would not
/// fit the card; scrolling them keeps every control reachable instead of
/// overflowing.
const double mealPinnedSelectorMinHeight = 220;

class MealSurfaceBody extends ConsumerWidget {
  const MealSurfaceBody({
    super.key,
    required this.expanded,
    this.fillHeight = false,
  });

  final bool expanded;
  final bool fillHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(northstarMealControllerProvider);
    final controller = ref.read(northstarMealControllerProvider.notifier);
    final theme = Theme.of(context);
    final slot = state.selectedSlot;

    final Widget content;
    if (slot == null || slot.isLoading) {
      content = const WorldCardSkeleton(label: 'Dein Essen wird geladen');
    } else if (slot.hasError) {
      content = _SlotError(onRetry: controller.retry);
    } else {
      content = _SlotContent(
        slot: slot.requireValue,
        expanded: expanded,
        busy: state.busy,
        // In a bounded (scrolling) card the actions are pinned below the
        // scroll area instead, so they stay reachable without covering content.
        inlineActions: !fillHeight,
      );
    }

    final actionError =
        state.actionError == null
            ? null
            : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                state.actionError!,
                key: const Key('meal-action-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            );

    final header = WorldCardHeader(
      title: 'Dein Essen',
      expanded: expanded,
      toggleKey: Key(
        expanded ? 'meal-collapse-button' : 'meal-fullscreen-button',
      ),
      onToggle:
          () =>
              expanded
                  ? Navigator.of(context).maybePop()
                  : openMealFullscreen(context),
    );
    final selector = _SlotSelector(
      selected: state.selected,
      onSelected: controller.select,
    );

    final pinnedMeal = slot?.valueOrNull?.meal;

    if (!fillHeight) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 4),
          selector,
          const SizedBox(height: 14),
          content,
          if (actionError != null) actionError,
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final pinSelector =
            constraints.maxHeight >= mealPinnedSelectorMinHeight * scale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            const SizedBox(height: 4),
            if (pinSelector) ...[selector, const SizedBox(height: 14)],
            Expanded(
              child: SingleChildScrollView(
                key: const Key('meal-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!pinSelector) ...[selector, const SizedBox(height: 14)],
                    content,
                    if (actionError != null) actionError,
                  ],
                ),
              ),
            ),
            if (pinnedMeal != null && !pinnedMeal.isDone)
              Padding(
                key: const Key('meal-pinned-actions'),
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: _MealActions(meal: pinnedMeal, busy: state.busy),
              ),
          ],
        );
      },
    );
  }
}

class _SlotSelector extends StatelessWidget {
  const _SlotSelector({required this.selected, required this.onSelected});

  final MealSlotKind selected;
  final ValueChanged<MealSlotKind> onSelected;

  @override
  Widget build(BuildContext context) {
    final accent = SavvyWorld.dashboard.accent;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final slot in MealSlotKind.values)
          ChoiceChip(
            key: Key('meal-slot-${slot.wire}'),
            label: Text(slot.label),
            selected: slot == selected,
            showCheckmark: false,
            selectedColor: accent.withValues(alpha: 0.25),
            side: BorderSide(
              color: slot == selected ? accent : AppColors.border,
            ),
            labelStyle: TextStyle(
              fontWeight: slot == selected ? FontWeight.w800 : FontWeight.w600,
              color:
                  slot == selected
                      ? AppColors.textPrimary
                      : AppColors.textMuted,
            ),
            onSelected: (_) => onSelected(slot),
          ),
      ],
    );
  }
}

class _SlotError extends StatelessWidget {
  const _SlotError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Dein Essen konnte nicht geladen werden.',
          key: const Key('meal-slot-error'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: onRetry,
          child: const Text('Erneut versuchen'),
        ),
      ],
    );
  }
}

class _SlotContent extends ConsumerWidget {
  const _SlotContent({
    required this.slot,
    required this.expanded,
    required this.busy,
    this.inlineActions = true,
  });

  final MealSlotState slot;
  final bool expanded;
  final bool busy;
  final bool inlineActions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final meal = slot.meal;
    if (meal == null) {
      return Text(
        slotUnavailableMessage(slot.unavailableReason),
        key: const Key('meal-unavailable'),
        style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
      );
    }
    final accent = SavvyWorld.dashboard.accent;
    final dailyTarget = ref.watch(dailyCalorieTargetProvider);
    final recommendedTime =
        ref
            .watch(
              mealTimeRecommendationProvider(
                MealTimeKey(meal.slot, meal.date, meal.totalMinutes),
              ),
            )
            .valueOrNull;
    final dailyShare = dailyCalorieSharePercent(
      mealKcal: meal.totalKcal,
      dailyTargetKcal: dailyTarget,
    );

    final visibleLines = expanded ? meal.lines : meal.lines.take(4).toList();
    final hiddenLines = meal.lines.length - visibleLines.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          meal.name,
          key: const Key('meal-name'),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _Fact(
              icon: Icons.schedule_rounded,
              // Real signals only: slot, local time, cooking duration and (when
              // connected) the device calendar. Without calendar data the text
              // states the slot's typical window - never a made-up exact time,
              // never labelled as calendar-based.
              text: mealTimeFactText(recommendedTime),
              keyValue: 'meal-recommended-time',
            ),
            _Fact(
              icon: Icons.timer_outlined,
              text:
                  meal.totalMinutes == null
                      ? 'Kochdauer unbekannt'
                      : 'Kochdauer: ${meal.totalMinutes} Min',
              keyValue: 'meal-cook-time',
            ),
            _Fact(
              icon: Icons.local_fire_department_outlined,
              text: _dailyShareText(
                share: dailyShare,
                kcalKnown: meal.totalKcal != null,
                targetKnown: dailyTarget != null && dailyTarget > 0,
              ),
              keyValue: 'meal-daily-share',
            ),
            if (meal.isBatchCook)
              _Fact(
                icon: Icons.inventory_2_outlined,
                text: 'Meal Prep · ${meal.batchPortions} Mahlzeiten',
                keyValue: 'meal-prep-badge',
              )
            else if (meal.isPreparedPortion)
              _Fact(
                icon: Icons.inventory_2_outlined,
                text:
                    meal.prepCookDate == null
                        ? 'Meal Prep · vorbereitet'
                        : 'Meal Prep · gekocht ${mealShortDate(meal.prepCookDate!)}',
                keyValue: 'meal-prep-badge',
              ),
            if (meal.isFuture)
              _Fact(
                icon: Icons.event_rounded,
                text: 'Vorschau · ${mealShortDate(meal.date)}',
                keyValue: 'meal-future-preview',
              ),
            if (meal.nutritionPrecision == 'uncertain')
              const _Fact(
                icon: Icons.info_outline_rounded,
                text: 'Nährwerte ungefähr (ganze Packung)',
                keyValue: 'meal-nutrition-uncertain',
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          meal.isBatchCook
              ? 'ZUTATEN FÜR ${meal.batchPortions} MAHLZEITEN'
              : 'ZUTATEN',
          key: const Key('meal-ingredients-title'),
          style: theme.textTheme.labelMedium?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        if (meal.isPreparedPortion && meal.lines.isEmpty)
          Text(
            'Schon vorbereitet – für diese Portion musst du nichts kochen.',
            key: const Key('meal-prepared-portion'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          )
        else if (meal.lines.isEmpty)
          Text(
            'Für dieses Essen sind keine Zutaten hinterlegt.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          )
        else
          for (final line in visibleLines)
            _IngredientRow(line: line, accent: accent),
        if (hiddenLines > 0)
          TextButton(
            key: const Key('meal-more-ingredients'),
            onPressed: () => openMealFullscreen(context),
            child: Text('+$hiddenLines weitere im Vollbild'),
          ),
        const SizedBox(height: 12),
        _Instructions(meal: meal, expanded: expanded),
        const SizedBox(height: 14),
        if (meal.isDone)
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: AppColors.success,
                size: 20,
              ),
              const SizedBox(width: 6),
              Text(
                'Erledigt',
                key: const Key('meal-done-label'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.success,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          )
        else if (inlineActions)
          _MealActions(meal: meal, busy: busy),
      ],
    );
  }
}

/// One ingredient: the name, and - unless the backend marks the line as
/// name-only (a spice) - its executable amount. A package that rounded the
/// amount is stated beneath the name, so "500 g" is never unexplained.
class _IngredientRow extends StatelessWidget {
  const _IngredientRow({required this.line, required this.accent});

  final MealLine line;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = mealLineAmountText(line);
    final package = mealLinePackageText(line);
    return Padding(
      key: Key('meal-line-${line.position}'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.isOptional
                      ? '${line.displayName} (optional)'
                      : line.displayName,
                  style: theme.textTheme.bodyMedium,
                ),
                if (package != null)
                  Text(
                    package,
                    key: Key('meal-line-package-${line.position}'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          if (amount != null) ...[
            const SizedBox(width: 8),
            Text(
              amount,
              key: Key('meal-line-amount-${line.position}'),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color:
                    line.transformation == 'unchanged' ||
                            line.transformation == 'scaled'
                        ? AppColors.textPrimary
                        : accent,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Visible text of the daily-goal fact. Percentages are shown only when both
/// the meal's kcal and the daily target are known.
String _dailyShareText({
  required int? share,
  required bool kcalKnown,
  required bool targetKnown,
}) {
  if (share != null) return '$share % deines Tagesbedarfs';
  if (!kcalKnown) return 'Kalorien unbekannt';
  if (!targetKnown) return 'Tagesziel noch nicht festgelegt';
  return 'Tagesanteil nicht verfügbar';
}

/// Edit / Refresh / Done as ONE horizontal row of icon-only buttons. Fixed
/// 48 px targets, so the row never stacks or reflows at any text scale.
/// Tooltips double as the accessibility labels.
class _MealActions extends ConsumerWidget {
  const _MealActions({required this.meal, required this.busy});

  final MealCard meal;
  final bool busy;

  static const _size = BoxConstraints.tightFor(width: 48, height: 48);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(northstarMealControllerProvider.notifier);
    final accent = SavvyWorld.dashboard.accent;

    return Row(
      key: const Key('meal-actions'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton.outlined(
          key: const Key('meal-edit-button'),
          tooltip: 'Ändern',
          constraints: _size,
          onPressed:
              busy || meal.variantId == null
                  ? null
                  : () => showMealEditSheet(context),
          icon: const Icon(Icons.edit_rounded, size: 22),
        ),
        // The gaps give way before a 48 px target ever leaves the card.
        const Flexible(child: SizedBox(width: 16)),
        IconButton.outlined(
          key: const Key('meal-refresh-button'),
          tooltip: 'Neu vorschlagen',
          constraints: _size,
          // A prepared Meal Prep portion has no variant of its own but can
          // still be replaced (the backend detaches it from the batch).
          onPressed:
              busy || (meal.variantId == null && !meal.isPreparedPortion)
                  ? null
                  : () async {
                    final status = await controller.refreshMeal();
                    if (!context.mounted) return;
                    final message = switch (status) {
                      MealRefreshStatus.noAlternative =>
                        'Gerade gibt es keine andere passende Idee.',
                      MealRefreshStatus.stale =>
                        'Das Essen hatte sich schon geändert.',
                      _ => null,
                    };
                    if (message != null) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
          icon: const Icon(Icons.autorenew_rounded, size: 22),
        ),
        // A future day is a plan preview: it can be replaced or edited, but
        // there is nothing to complete yet - so there is no Done control.
        if (!meal.isFuture) ...[
          const Flexible(child: SizedBox(width: 16)),
          IconButton.filled(
            key: const Key('meal-done-button'),
            tooltip: 'Erledigt',
            constraints: _size,
            style: IconButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: AppColors.background,
            ),
            onPressed:
                busy
                    ? null
                    : () async {
                      HapticFeedback.lightImpact();
                      await controller.markDone();
                    },
            icon: const Icon(Icons.check_rounded, size: 24),
          ),
        ],
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text, required this.keyValue});

  final IconData icon;
  final String text;
  final String keyValue;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: Key(keyValue),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

class _Instructions extends StatelessWidget {
  const _Instructions({required this.meal, required this.expanded});

  final MealCard meal;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: AppColors.textMuted,
    );
    final steps = meal.instructions;

    // The compact card carries no preparation steps: the full instructions
    // live in the fullscreen view only (B4-04).
    if (!expanded &&
        meal.instructionsStatus != InstructionsStatus.unavailableAfterSwap &&
        steps != null &&
        steps.isNotEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('meal-more-steps'),
          onPressed: () => openMealFullscreen(context),
          icon: const Icon(Icons.menu_book_rounded, size: 18),
          label: const Text('Anleitung im Vollbild'),
        ),
      );
    }

    Widget body;
    if (meal.instructionsStatus == InstructionsStatus.unavailableAfterSwap) {
      body = Text(
        'Die Anleitung passt nicht mehr zu deiner geänderten Zutat und wird '
        'deshalb nicht angezeigt.',
        key: const Key('meal-instructions-unavailable'),
        style: muted,
      );
    } else if (steps == null || steps.isEmpty) {
      body = Text(
        'Für dieses Essen ist keine Anleitung hinterlegt.',
        key: const Key('meal-instructions-none'),
        style: muted,
      );
    } else {
      final shown = steps;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < shown.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${i + 1}.', style: theme.textTheme.bodyMedium),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(shown[i], style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ANLEITUNG',
          style: theme.textTheme.labelMedium?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        body,
      ],
    );
  }
}

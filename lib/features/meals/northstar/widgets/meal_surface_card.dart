import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/nested_navigation.dart';
import '../../../../core/design/world_palette.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/world_surface_card.dart';
import '../models/northstar_meal_models.dart';
import '../state/northstar_meal_controller.dart';
import 'meal_edit_sheet.dart';

String formatMealAmount(double value) {
  final text = value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return text.replaceAll('.', ',');
}

/// The Dashboard's concrete meal decision: Breakfast / Lunch / Dinner in ONE
/// card, a concrete variant with concrete quantities, Edit / Refresh / Done.
class MealSurfaceCard extends StatelessWidget {
  const MealSurfaceCard({super.key});

  @override
  Widget build(BuildContext context) {
    return WorldSurfaceCard(
      key: const Key('meal-surface-card'),
      accent: SavvyWorld.dashboard.accent,
      emphasis: WorldSurfaceEmphasis.primary,
      padding: const EdgeInsets.all(18),
      borderRadius: 18,
      child: const MealSurfaceBody(expanded: false),
    );
  }
}

/// Fullscreen is ONLY a layout expansion of the same state: it reads the same
/// controller and creates no second data source.
class MealFullscreenScreen extends StatelessWidget {
  const MealFullscreenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Mahlzeit')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: const [MealSurfaceBody(expanded: true)],
        ),
      ),
    );
  }
}

Future<void> openMealFullscreen(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'nested/meal-fullscreen'),
      builder: (_) => NestedWorldBackdrop(
        world: SavvyWorld.dashboard,
        child: const MealFullscreenScreen(),
      ),
    ));

class MealSurfaceBody extends ConsumerWidget {
  const MealSurfaceBody({super.key, required this.expanded});

  final bool expanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(northstarMealControllerProvider);
    final controller = ref.read(northstarMealControllerProvider.notifier);
    final theme = Theme.of(context);
    final accent = SavvyWorld.dashboard.accent;
    final slot = state.selectedSlot;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'DEIN ESSEN',
                style: theme.textTheme.labelMedium?.copyWith(color: accent),
              ),
            ),
            if (!expanded)
              IconButton(
                key: const Key('meal-fullscreen-button'),
                tooltip: 'Vollbild',
                visualDensity: VisualDensity.compact,
                onPressed: () => openMealFullscreen(context),
                icon: const Icon(Icons.open_in_full_rounded, size: 20),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SlotSelector(
          selected: state.selected,
          onSelected: controller.select,
        ),
        const SizedBox(height: 14),
        if (slot == null || slot.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (slot.hasError)
          _SlotError(onRetry: controller.retry)
        else
          _SlotContent(slot: slot.requireValue, expanded: expanded, busy: state.busy),
        if (state.actionError != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              state.actionError!,
              key: const Key('meal-action-error'),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
            ),
          ),
      ],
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
              color: slot == selected ? AppColors.textPrimary : AppColors.textMuted,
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
        OutlinedButton(onPressed: onRetry, child: const Text('Erneut versuchen')),
      ],
    );
  }
}

class _SlotContent extends ConsumerWidget {
  const _SlotContent({required this.slot, required this.expanded, required this.busy});

  final MealSlotState slot;
  final bool expanded;
  final bool busy;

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
    final controller = ref.read(northstarMealControllerProvider.notifier);
    final accent = SavvyWorld.dashboard.accent;

    final visibleLines = expanded ? meal.lines : meal.lines.take(4).toList();
    final hiddenLines = meal.lines.length - visibleLines.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          meal.name,
          key: const Key('meal-name'),
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _Fact(
              icon: Icons.schedule_rounded,
              // Read-only; never invented. Real availability truth can fill it.
              text: 'Empfohlene Zeit: noch nicht ermittelt',
              keyValue: 'meal-recommended-time',
            ),
            _Fact(
              icon: Icons.timer_outlined,
              text: meal.totalMinutes == null
                  ? 'Kochdauer unbekannt'
                  : 'Kochdauer: ${meal.totalMinutes} Min',
              keyValue: 'meal-cook-time',
            ),
            if (meal.totalKcal != null)
              _Fact(
                icon: Icons.local_fire_department_outlined,
                text: '${meal.totalKcal!.round()} kcal',
                keyValue: 'meal-kcal',
              ),
            if (meal.isPrepFollowUp)
              _Fact(
                icon: Icons.inventory_2_outlined,
                text: 'Meal Prep',
                keyValue: 'meal-prep-badge',
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'ZUTATEN',
          style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 6),
        if (meal.lines.isEmpty)
          Text(
            'Für dieses Essen sind keine Zutaten hinterlegt.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          )
        else
          for (final line in visibleLines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      line.isOptional ? '${line.displayName} (optional)' : line.displayName,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${formatMealAmount(line.quantity)} ${line.unit}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: line.transformation == 'unchanged' || line.transformation == 'scaled'
                          ? AppColors.textPrimary
                          : accent,
                    ),
                  ),
                ],
              ),
            ),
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
              Icon(Icons.check_circle_rounded, color: AppColors.success, size: 20),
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
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('meal-edit-button'),
                onPressed: busy || meal.variantId == null
                    ? null
                    : () => showMealEditSheet(context),
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('Ändern'),
              ),
              OutlinedButton.icon(
                key: const Key('meal-refresh-button'),
                onPressed: busy || meal.variantId == null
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
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(message)));
                        }
                      },
                icon: const Icon(Icons.autorenew_rounded, size: 18),
                label: const Text('Neu vorschlagen'),
              ),
              FilledButton.icon(
                key: const Key('meal-done-button'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: AppColors.background,
                ),
                onPressed: busy
                    ? null
                    : () async {
                        HapticFeedback.lightImpact();
                        await controller.markDone();
                      },
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Erledigt'),
              ),
            ],
          ),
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
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AppColors.textMuted),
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
    final muted = theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted);
    final steps = meal.instructions;

    Widget body;
    if (meal.instructionsStatus == InstructionsStatus.unavailableAfterSwap) {
      body = Text(
        'Die Anleitung passt nicht mehr zu deiner geänderten Zutat und wird '
        'deshalb nicht angezeigt.',
        key: const Key('meal-instructions-unavailable'),
        style: muted,
      );
    } else if (steps == null || steps.isEmpty) {
      body = Text('Für dieses Essen ist keine Anleitung hinterlegt.',
          key: const Key('meal-instructions-none'), style: muted);
    } else {
      final shown = expanded ? steps : steps.take(2).toList();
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
                  Expanded(child: Text(shown[i], style: theme.textTheme.bodyMedium)),
                ],
              ),
            ),
          if (!expanded && steps.length > shown.length)
            TextButton(
              key: const Key('meal-more-steps'),
              onPressed: () => openMealFullscreen(context),
              child: Text('+${steps.length - shown.length} weitere Schritte im Vollbild'),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ANLEITUNG',
          style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 6),
        body,
      ],
    );
  }
}

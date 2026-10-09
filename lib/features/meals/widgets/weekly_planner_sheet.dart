import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../models/meal_plan_models.dart';
import '../state/weekly_plan_controller.dart';

/// POL-57 P0E — the Weekly Planner: "Wie möchtest du die nächsten Tage
/// essen?" A deterministic decision engine, not a recommendation/AI
/// feature — see `weekly_plan_controller.dart`'s docstring.
///
/// Scope note: this V1 presents the generated plan as a reviewable result
/// list rather than a swipeable per-recipe accept/skip card stack. The
/// generation itself is already deterministic and safe (never overwrites
/// an existing planned meal — see the conflict list below), so a working
/// one-tap plan beats a half-built swipe interaction; per-meal removal
/// remains reachable via the existing meal-plan UI. A future pass can add
/// swipe review in front of this same generation call without touching
/// its logic.
Future<void> showWeeklyPlannerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: const _WeeklyPlannerSheet(),
    ),
  );
}

class _WeeklyPlannerSheet extends ConsumerStatefulWidget {
  const _WeeklyPlannerSheet();

  @override
  ConsumerState<_WeeklyPlannerSheet> createState() => _WeeklyPlannerSheetState();
}

class _WeeklyPlannerSheetState extends ConsumerState<_WeeklyPlannerSheet> {
  WeeklyPlanMode _mode = WeeklyPlanMode.fresh;
  WeeklyPlanDietary _dietary = WeeklyPlanDietary.none;

  // `weeklyPlanControllerProvider` is `autoDispose` and this sheet is its
  // only consumer — once the sheet's subtree unmounts (no more watchers),
  // Riverpod tears the notifier down on its own, so the next open always
  // starts from a fresh `WeeklyPlanState()`. `reset()` still exists on the
  // controller for an explicit in-sheet "start over" action; disposal
  // itself must never call `ref` (unsafe after unmount — see
  // `ConsumerState.dispose`'s own contract), so it isn't called here.

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(weeklyPlanControllerProvider);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: AppColors.accentGradient,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.calendar_month_rounded,
                      color: Colors.white, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Wochenplan', style: theme.textTheme.titleLarge),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (state.result == null) ...[
              Text('Wie möchtest du die nächsten Tage essen?',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 10),
              for (final mode in WeeklyPlanMode.values) ...[
                _ModeCard(
                  mode: mode,
                  selected: _mode == mode,
                  onTap: state.isGenerating
                      ? null
                      : () => setState(() => _mode = mode),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 10),
              Text('Ernährungsweise', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final dietary in WeeklyPlanDietary.values)
                    ChoiceChip(
                      label: Text(dietary.label),
                      selected: _dietary == dietary,
                      onSelected: state.isGenerating
                          ? null
                          : (_) => setState(() => _dietary = dietary),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              if (state.error != null) ...[
                Text(state.error!,
                    style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
                const SizedBox(height: 10),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: state.isGenerating
                      ? null
                      : () => ref
                          .read(weeklyPlanControllerProvider.notifier)
                          .generate(mode: _mode, dietary: _dietary),
                  child: state.isGenerating
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Plan erstellen'),
                ),
              ),
            ] else
              _PlanResult(result: state.result!),
          ],
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({required this.mode, required this.selected, required this.onTap});

  final WeeklyPlanMode mode;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: mode.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primaryAccent.withValues(alpha: 0.12)
                : AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.primaryAccent : AppColors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected ? AppColors.primaryAccent : AppColors.textMuted,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(mode.label, style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
                    Text(mode.description,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: AppColors.textMuted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The generated plan's result — always the real outcome (created meals +
/// any skipped conflicts), never a fabricated "all done" state.
class _PlanResult extends StatelessWidget {
  const _PlanResult({required this.result});

  final WeeklyPlanResult result;

  static const _slotLabels = {
    'breakfast': 'Frühstück',
    'lunch': 'Mittag',
    'dinner': 'Abend',
    'snack': 'Snack',
  };
  static const _weekdays = [
    'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So',
  ];

  String _formatDate(DateTime d) =>
      '${_weekdays[d.weekday - 1]}, ${d.day}.${d.month}.';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (result.created.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Kein Plan erstellt — alle passenden Termine waren bereits belegt.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          _CloseButton(),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${result.created.length} Mahlzeiten geplant.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.success),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final meal in result.created)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 80,
                  child: Text(_formatDate(meal.date), style: theme.textTheme.bodySmall),
                ),
                SizedBox(
                  width: 70,
                  child: Text(_slotLabels[meal.slot] ?? meal.slot,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted)),
                ),
                Expanded(
                  child: Text(meal.name, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
        if (result.conflicts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '${result.conflicts.length} Termine waren schon belegt und wurden '
            'nicht überschrieben.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Today und deine Einkaufsliste sind aktualisiert.',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 12),
        _CloseButton(),
      ],
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Fertig'),
      ),
    );
  }
}

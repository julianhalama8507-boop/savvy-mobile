import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/animation_system.dart';
import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../models/calories_models.dart';
import '../state/calories_controller.dart';

/// Today's individual log entries ("what did I log") — a plain list, never
/// a second calorie total. Each row can be deleted; the row shows its own
/// loading state and the delete affordance disables while any delete for
/// this list is in flight (see [CaloriesUiController]).
class CalorieLogList extends ConsumerWidget {
  const CalorieLogList({super.key, required this.entries});

  final List<CalorieLogEntry> entries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            vertical: Spacing.xxl, horizontal: Spacing.lg),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: Corners.cardRadius,
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Icon(Icons.restaurant_rounded,
                size: 28, color: AppColors.textMuted),
            const SizedBox(height: Spacing.sm),
            Text(
              'Heute noch nichts geloggt.',
              style:
                  theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    final ui = ref.watch(caloriesUiControllerProvider);

    return Column(
      children: [
        for (final entry in entries) ...[
          _LogRow(
            entry: entry,
            isDeleting: ui.isDeleting(entry.id),
            deleteDisabled: ui.deletingLogId != null && !ui.isDeleting(entry.id),
            onDelete: () =>
                ref.read(caloriesUiControllerProvider.notifier).deleteLog(entry.id),
          ),
          const SizedBox(height: Spacing.sm),
        ],
      ],
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.entry,
    required this.isDeleting,
    required this.deleteDisabled,
    required this.onDelete,
  });

  final CalorieLogEntry entry;
  final bool isDeleting;
  final bool deleteDisabled;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // SPEC-011F: the real Nutrition contract has no `grams` column — a
    // logged entry's quantity-in-grams is never round-tripped from the
    // backend, so it is never shown here either (never fabricated).
    final subtitleParts = <String>[
      '${entry.calories.toStringAsFixed(0)} kcal',
    ];

    return AnimatedOpacity(
      opacity: isDeleting ? 0.5 : 1,
      duration: Motion.fast,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: Spacing.lg, vertical: Spacing.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: Corners.cardRadius,
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.itemName, style: theme.textTheme.bodyLarge),
                  const SizedBox(height: Spacing.xxs),
                  Text(
                    subtitleParts.join(' · '),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 36,
              height: 36,
              child: isDeleting
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : PressableScale(
                      onTap: deleteDisabled ? null : onDelete,
                      child: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: deleteDisabled
                            ? AppColors.textMuted.withValues(alpha: 0.4)
                            : AppColors.textMuted,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

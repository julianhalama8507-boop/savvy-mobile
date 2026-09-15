import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/today_models.dart';

/// SPEC-025A: the semantic snooze-window picker — `later_today` /
/// `tomorrow` / `this_week`, never a raw timestamp/date picker (see
/// [SnoozeWindow]).
class SnoozeWindowSheet extends StatelessWidget {
  const SnoozeWindowSheet({super.key});

  static Future<SnoozeWindow?> show(BuildContext context) {
    return showModalBottomSheet<SnoozeWindow>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const SnoozeWindowSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Später erinnern', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Diese Empfehlung wird für den gewählten Zeitraum ausgeblendet.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 16),
            ...SnoozeWindow.values.map(
              (window) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.snooze_rounded),
                title: Text(window.label),
                onTap: () => Navigator.of(context).pop(window),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

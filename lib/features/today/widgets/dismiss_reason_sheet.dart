import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/today_models.dart';

/// SPEC-025A: the low-friction dismiss-reason picker.
///
/// A closed, five-value vocabulary (see [DismissReason]) — no free-text
/// field. Reuses the app's standard modal-bottom-sheet convention (see
/// `item_edit_sheet.dart`/`kitchen_audit_sheet.dart`) rather than
/// introducing a new sheet shape just for this.
class DismissReasonSheet extends StatelessWidget {
  const DismissReasonSheet({super.key});

  static Future<DismissReason?> show(BuildContext context) {
    return showModalBottomSheet<DismissReason>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const DismissReasonSheet(),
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
            Text('Warum verwerfen?', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Hilft POLAWARE, diese Empfehlung heute nicht erneut zu zeigen.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: DismissReason.values
                  .map(
                    (reason) => ActionChip(
                      label: Text(reason.label),
                      onPressed: () => Navigator.of(context).pop(reason),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ),
      ),
    );
  }
}

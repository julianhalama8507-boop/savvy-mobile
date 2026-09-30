import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/state/session_controller.dart';
import '../models/finance_models.dart';
import '../state/finance_controller.dart';

/// "Ausgaben (Monat)": the current month's recorded food expenses, with a
/// safe correction path — "Ausgabe löschen".
///
/// Deletion is a CORRECTION of a wrongly recorded expense, not an edit of
/// history: the backend removes exactly that expense and reverses exactly
/// its own WG-ledger effect. Only the person who recorded an expense sees
/// the action (the backend enforces it either way and answers 403). This
/// never touches settlements, consumption debts, purchases or price data.
class ExpenseHistoryCard extends ConsumerWidget {
  const ExpenseHistoryCard({super.key});

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    Expense expense,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Ausgabe löschen?'),
            content: Text(
              '„${expense.description}“ (${_euro(expense.amount)}) wird '
              'entfernt und ihre WG-Abrechnung rückgängig gemacht.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Abbrechen'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Ausgabe löschen'),
              ),
            ],
          ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(financeControllerProvider.notifier).deleteExpense(expense);
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Ausgabe gelöscht.')));
    } catch (e) {
      if (!context.mounted) return;
      final message =
          e is ApiException && e.isNotFound
              ? 'Diese Ausgabe existiert nicht mehr.'
              : e is ApiException
              ? e.message
              : 'Konnte nicht gelöscht werden.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final history = ref.watch(expenseHistoryProvider);
    final myUserId = ref.watch(sessionControllerProvider).valueOrNull?.userId;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('AUSGABEN (MONAT)', style: theme.textTheme.labelMedium),
            const SizedBox(height: 10),
            history.when(
              skipLoadingOnRefresh: true,
              loading:
                  () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              error:
                  (error, _) => Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Ausgaben konnten nicht geladen werden.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => ref.invalidate(expenseHistoryProvider),
                        child: const Text('Erneut versuchen'),
                      ),
                    ],
                  ),
              data: (expenses) {
                if (expenses.isEmpty) {
                  return Text(
                    'In diesem Monat wurde noch keine Ausgabe erfasst.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final expense in expenses)
                      _ExpenseRow(
                        expense: expense,
                        canDelete:
                            myUserId != null && expense.ownerId == myUserId,
                        onDelete: () => _delete(context, ref, expense),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  const _ExpenseRow({
    required this.expense,
    required this.canDelete,
    required this.onDelete,
  });

  final Expense expense;
  final bool canDelete;
  final VoidCallback onDelete;

  String get _subtitle {
    final d = expense.occurredAt;
    final date =
        '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.';
    final split = expense.split;
    final shared =
        split == null ? 'Persönlich' : 'Geteilt (${split.shares.length})';
    return '$date · $shared';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expense.description.isEmpty ? 'Ausgabe' : expense.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  _subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          Text(
            _euro(expense.amount),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (canDelete)
            IconButton(
              tooltip: 'Ausgabe löschen',
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}

String _euro(double value) =>
    '${value.toStringAsFixed(2).replaceAll('.', ',')} €';

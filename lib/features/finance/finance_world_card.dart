import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_card_chrome.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import 'finance_screen.dart';
import 'models/finance_models.dart';
import 'state/finance_controller.dart';
import 'widgets/add_expense_sheet.dart';

String _euro(double value) => '${value.toStringAsFixed(2)} €';

/// "2 offene Ausgleiche" - the number of open settlements that involve the
/// current member, or `null` when there are none (nothing is shown then).
String? financeOpenObligationsText(int count) => switch (count) {
  0 => null,
  1 => '1 offener Ausgleich im Haushalt',
  _ => '$count offene Ausgleiche im Haushalt',
};

/// FINANCE ("FINANZEN"): the third World Card, compact form. Only the most
/// useful beta signals - monthly budget, open WG obligations, one recent
/// movement and Add Expense. Everything else is in the fullscreen form. It
/// reads the same providers as [FinanceScreen]; no state of its own.
class FinanceWorldCard extends ConsumerWidget {
  const FinanceWorldCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final finance = ref.watch(financeControllerProvider);
    final accent = SavvyWorld.finance.accent;
    final theme = Theme.of(context);
    final overview = finance.valueOrNull;

    final Widget body;
    if (overview != null) {
      body = _CompactBody(overview: overview);
    } else if (finance.hasError) {
      body = WorldCardRetry(
        message: 'Die Finanzen konnten nicht geladen werden.',
        onRetry: () => ref.read(financeControllerProvider.notifier).refresh(),
      );
    } else {
      body = const WorldCardSkeleton(label: 'Finanzen werden geladen');
    }

    return WorldCardFrame(
      key: const Key('finance-world-card'),
      accent: accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The header's own context lives INSIDE the card frame, so the fullscreen
          // route can grow out of exactly this card's rectangle.
          Builder(
            builder:
                (headerContext) => WorldCardHeader(
                  title: 'Finanzen',
                  accent: accent,
                  expanded: false,
                  toggleKey: const Key('finance-fullscreen-button'),
                  titleStyle: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  onToggle: () => openFinanceFullscreen(headerContext),
                ),
          ),
          const SizedBox(height: 8),
          Expanded(child: SingleChildScrollView(child: body)),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('finance-add-expense-button'),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: const StadiumBorder(),
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              showAddExpenseSheet(context);
            },
            icon: const Icon(Icons.add_rounded),
            label: const Text('Ausgabe erfassen'),
          ),
        ],
      ),
    );
  }
}

class _CompactBody extends ConsumerWidget {
  const _CompactBody({required this.overview});

  final FinanceOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = overview.status;
    final overspent = status.remaining < 0;
    final obligations = financeOpenObligationsText(
      overview.myOpenSettlements.length,
    );
    final history = ref.watch(expenseHistoryProvider);
    final latest = history.valueOrNull?.firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'MONATSBUDGET',
          style: theme.textTheme.labelMedium?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _euro(status.remaining),
          key: const Key('finance-remaining'),
          style: theme.textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: overspent ? AppColors.error : AppColors.success,
          ),
        ),
        Text(
          'übrig von ${_euro(status.budget)}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            key: const Key('finance-budget-bar'),
            value: status.spentFraction.clamp(0.0, 1.0),
            minHeight: 10,
            backgroundColor: AppColors.surfaceVariant,
            color: overspent ? AppColors.error : SavvyWorld.finance.accent,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${_euro(status.spent)} ausgegeben (Monat)',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        if (obligations != null) ...[
          const SizedBox(height: 16),
          Row(
            key: const Key('finance-obligations'),
            children: [
              const Icon(
                Icons.groups_rounded,
                size: 20,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(obligations)),
            ],
          ),
        ],
        const SizedBox(height: 16),
        _RecentMovement(latest: latest, loading: history.isLoading),
      ],
    );
  }
}

class _RecentMovement extends StatelessWidget {
  const _RecentMovement({required this.latest, required this.loading});

  final Expense? latest;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (latest == null) {
      // Loading or failed history shows nothing (the budget above is the
      // signal); a genuinely empty month says so.
      if (loading) return const SizedBox.shrink();
      return Text(
        'Noch keine Ausgaben in diesem Monat.',
        key: const Key('finance-no-movement'),
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      );
    }
    final expense = latest!;
    return Row(
      key: const Key('finance-recent-movement'),
      children: [
        const Icon(
          Icons.receipt_long_rounded,
          size: 20,
          color: AppColors.textSecondary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            expense.description,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          _euro(expense.amount),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

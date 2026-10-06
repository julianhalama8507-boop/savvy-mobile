import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_card_chrome.dart';
import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_hero.dart';
import '../../core/widgets/world_surface_card.dart';
import 'models/finance_models.dart';
import 'state/finance_controller.dart';
import 'widgets/add_expense_sheet.dart';
import 'widgets/expense_history_card.dart';
import 'widgets/waste_efficiency_meter.dart';
import 'widgets/wg_ledger_card.dart';

/// Opens the fullscreen form of the Finance World Card.
Future<void> openFinanceFullscreen(BuildContext context) =>
    openWorldCardFullscreen<void>(
      context,
      routeName: 'nested/finance-fullscreen',
      world: SavvyWorld.finance,
      builder: (_) => const FinanceScreen(),
    );

/// The fullscreen form of the Finance World Card (SPEC-003 / SPEC-005,
/// refreshed for SPEC-010): budget hero, WG ledger, efficiency, stats, the full
/// expense history (with delete/reversal) and Add Expense. It reads the same
/// controllers as the compact card.
///
/// It is no longer a root screen and has no AppBar: Settings, Profile,
/// Household and Logout live behind the global Settings gear (the debug-only
/// Test-Reset moved there too).
class FinanceScreen extends ConsumerWidget {
  const FinanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final finance = ref.watch(financeControllerProvider);

    return WorldCardFullscreenPage(
      accent: SavvyWorld.finance.accent,
      framePadding: EdgeInsets.zero,
      floatingActionButton: const _AddExpenseFab(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(WorldCardFrame.radius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
              child: WorldCardHeader(
                title: 'Finanzen',
                accent: SavvyWorld.finance.accent,
                expanded: true,
                toggleKey: const Key('finance-collapse-button'),
                titleStyle: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                onToggle: () => Navigator.of(context).maybePop(),
              ),
            ),
            Expanded(
              child: AsyncView<FinanceOverview>(
                value: finance,
                onRetry:
                    () =>
                        ref.read(financeControllerProvider.notifier).refresh(),
                builder:
                    (context, overview) => WorldRefresh(
                      world: SavvyWorld.finance,
                      onRefresh:
                          () =>
                              ref
                                  .read(financeControllerProvider.notifier)
                                  .refresh(),
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(
                          Spacing.pageGutter,
                          Spacing.sm,
                          Spacing.pageGutter,
                          Spacing.xxl + 56,
                        ),
                        children: [
                          // SPEC-010: the Budget Hero is the Finance anchor.
                          _BudgetHero(status: overview.status),
                          const SizedBox(height: Spacing.md),
                          WgLedgerCard(
                            openEntries: overview.myOpenSettlements,
                            currentMemberId:
                                overview.ledgerStatus.currentMemberId,
                            onSettle: (entry) => _settle(context, ref, entry),
                          ),
                          const SizedBox(height: Spacing.md),
                          WasteEfficiencyMeter(efficiency: overview.efficiency),
                          const SizedBox(height: Spacing.md),
                          Row(
                            children: [
                              Expanded(
                                child: _FinanceStatCard(
                                  icon: Icons.calendar_today_rounded,
                                  label: 'Pro Tag übrig',
                                  value:
                                      '${overview.status.dailyAllowance.toStringAsFixed(2)} €',
                                  accent: SavvyWorld.finance.accent,
                                ),
                              ),
                              const SizedBox(width: Spacing.md),
                              Expanded(
                                child: _FinanceStatCard(
                                  icon: Icons.receipt_long_rounded,
                                  label: 'Ausgegeben (Monat)',
                                  value:
                                      '${overview.status.spent.toStringAsFixed(2)} €',
                                  accent: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: Spacing.md),
                          const ExpenseHistoryCard(),
                        ],
                      ),
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _settle(
    BuildContext context,
    WidgetRef ref,
    LedgerEntry entry,
  ) async {
    try {
      await ref.read(financeControllerProvider.notifier).settle(entry);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${entry.amount.toStringAsFixed(2)} € an ${entry.creditor} '
            'als bezahlt markiert.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      final message =
          e is ApiException ? e.message : 'Konnte nicht gespeichert werden.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

/// SPEC-010 · Budget Hero — the Finance world's anchor.
///
/// Renders the remaining budget as the headline metric with a gradient
/// progress bar, and gives a single, subtle confirmation pulse the moment the
/// budget tips into overspend (Objective 10 — \"budget reached · subtle
/// pulse\").
class _BudgetHero extends StatelessWidget {
  const _BudgetHero({required this.status});

  final FinanceStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overspent = status.remaining < 0;

    return PopOnChange(
      trigger: overspent,
      maxScale: 1.015,
      child: WorldHero(
        world: SavvyWorld.finance,
        icon: Icons.account_balance_wallet_rounded,
        eyebrow: 'Monatsbudget',
        metric: '${status.remaining.toStringAsFixed(2)} €',
        metricColor: overspent ? AppColors.error : AppColors.success,
        caption: 'übrig von ${status.budget.toStringAsFixed(2)} €',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: Corners.pillRadius,
              child: SizedBox(
                height: 10,
                child: Stack(
                  children: [
                    Container(color: AppColors.surfaceElevated),
                    FractionallySizedBox(
                      widthFactor: status.spentFraction.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient:
                              overspent
                                  ? const LinearGradient(
                                    colors: [
                                      AppColors.warning,
                                      AppColors.error,
                                    ],
                                  )
                                  : LinearGradient(
                                    colors: [
                                      SavvyWorld.finance.accent.withValues(
                                        alpha: 0.7,
                                      ),
                                      SavvyWorld.finance.accent,
                                    ],
                                  ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Spacing.sm),
            Text(
              '${status.spent.toStringAsFixed(2)} € ausgegeben (Monat)',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// SPEC-014B — the real "add expense" entry point (none existed before).
/// Mirrors the Kitchen tab's `_QuickAddFab` visual pattern.
class _AddExpenseFab extends StatelessWidget {
  const _AddExpenseFab();

  @override
  Widget build(BuildContext context) {
    // Phase 6: framed in the Finance (red) world accent, not brand purple.
    final accent = SavvyWorld.finance.accent;
    return Container(
      key: const Key('finance-add-expense-fab'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [accent, Color.lerp(accent, Colors.black, 0.25)!],
        ),
        borderRadius: Corners.cardRadius,
        boxShadow: Elevations.soft(accent),
      ),
      child: FloatingActionButton.extended(
        heroTag: 'quick-add-finance',
        onPressed: () {
          HapticFeedback.selectionClick();
          showAddExpenseSheet(context);
        },
        backgroundColor: Colors.transparent,
        elevation: 0,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const Text('Ausgabe', style: TextStyle(color: Colors.white)),
      ),
    );
  }
}

class _FinanceStatCard extends StatelessWidget {
  const _FinanceStatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WorldSurfaceCard(
      accent: SavvyWorld.finance.accent,
      padding: const EdgeInsets.all(Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: accent),
          const SizedBox(height: Spacing.sm),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

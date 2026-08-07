import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/finance_models.dart';

/// SPEC-003 WG Splitwise Shared Ledger — promoted to the top of the
/// Finance view by SPEC-003.1 (Module C).
///
/// The card carries **no static section title**; its visual mood *is* the
/// information (state-driven styling):
///
///  * everything settled (net 0,00 €) → muted, desaturated "at rest" look,
///  * the user is owed money on balance → vibrant green glow,
///  * the user owes money on balance → attention-grabbing warning glow.
///
/// Every entry keeps the prominent "✓ Als bezahlt markieren" action; with
/// no open balances the settled state is shown — never dummy data.
class WgLedgerCard extends StatelessWidget {
  const WgLedgerCard({
    super.key,
    required this.openEntries,
    required this.onSettle,
  });

  final List<LedgerEntry> openEntries;
  final ValueChanged<LedgerEntry> onSettle;

  /// Net balance from the user's ("du") perspective:
  /// positive → others owe the user, negative → the user owes.
  double get _netBalance {
    var net = 0.0;
    for (final entry in openEntries) {
      if (entry.creditor.toLowerCase() == 'du') net += entry.amount;
      if (entry.debtor.toLowerCase() == 'du') net -= entry.amount;
    }
    return net;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final net = _netBalance;
    final settled = openEntries.isEmpty;
    final mood = _LedgerMood.of(settled: settled, netBalance: net);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: mood.border),
        boxShadow: [
          if (mood.glow != null)
            BoxShadow(
              color: mood.glow!,
              blurRadius: 26,
              offset: const Offset(0, 8),
            ),
        ],
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [mood.tint, AppColors.surface],
        ),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _LedgerHeadline(mood: mood, net: net, settled: settled),
          if (settled)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Keine offenen Beträge im Haushalt.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
            )
          else ...[
            const SizedBox(height: 16),
            for (final entry in openEntries) ...[
              _LedgerRow(
                entry: entry,
                mood: mood,
                onSettle: () => onSettle(entry),
              ),
              if (entry != openEntries.last) ...[
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 12),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

/// The three visual moods of the ledger. Colors deliberately reuse the
/// app-wide semantic palette so the state reads instantly.
class _LedgerMood {
  const _LedgerMood({
    required this.accent,
    required this.border,
    required this.tint,
    required this.icon,
    this.glow,
  });

  final Color accent;
  final Color border;
  final Color tint;
  final IconData icon;
  final Color? glow;

  static _LedgerMood of({required bool settled, required double netBalance}) {
    if (settled || netBalance.abs() < 0.005) {
      // Fully settled → calm, desaturated grayscale.
      return _LedgerMood(
        accent: AppColors.textMuted,
        border: Colors.white.withValues(alpha: 0.06),
        tint: Colors.white.withValues(alpha: 0.02),
        icon: Icons.check_circle_rounded,
      );
    }
    if (netBalance > 0) {
      // Others owe the user → positive green.
      return _LedgerMood(
        accent: AppColors.success,
        border: AppColors.success.withValues(alpha: 0.45),
        tint: AppColors.success.withValues(alpha: 0.10),
        glow: AppColors.success.withValues(alpha: 0.16),
        icon: Icons.trending_up_rounded,
      );
    }
    // The user owes → warm warning.
    return _LedgerMood(
      accent: AppColors.warning,
      border: AppColors.warning.withValues(alpha: 0.5),
      tint: AppColors.warning.withValues(alpha: 0.10),
      glow: AppColors.warning.withValues(alpha: 0.18),
      icon: Icons.notification_important_rounded,
    );
  }
}

class _LedgerHeadline extends StatelessWidget {
  const _LedgerHeadline({
    required this.mood,
    required this.net,
    required this.settled,
  });

  final _LedgerMood mood;
  final double net;
  final bool settled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final String headline;
    if (settled || net.abs() < 0.005) {
      headline = 'Alles beglichen';
    } else if (net > 0) {
      headline = 'Du bekommst ${_euro(net)}';
    } else {
      headline = 'Du schuldest ${_euro(-net)}';
    }

    return Row(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: mood.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(mood.icon, size: 22, color: mood.accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                headline,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: settled ? AppColors.textMuted : null,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'WG-Kasse mit deinem Haushalt',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.entry,
    required this.mood,
    required this.onSettle,
  });

  final LedgerEntry entry;
  final _LedgerMood mood;
  final VoidCallback onSettle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = _euro(entry.amount);
    final iOwe = entry.debtor.toLowerCase() == 'du';
    final counterpart = iOwe ? entry.creditor : entry.debtor;
    final sentence = iOwe
        ? 'Du schuldest ${entry.creditor} $amount'
        : '${entry.debtor} schuldet dir $amount';
    final rowAccent = iOwe ? AppColors.warning : AppColors.success;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: rowAccent.withValues(alpha: 0.16),
              child: Text(
                counterpart.characters.first.toUpperCase(),
                style: TextStyle(
                  color: rowAccent,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sentence,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  if (entry.memo.isNotEmpty)
                    Text(
                      'für ${entry.memo}',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              iOwe ? '−$amount' : '+$amount',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: rowAccent,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: onSettle,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Als bezahlt markieren'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            backgroundColor: AppColors.success.withValues(alpha: 0.18),
            foregroundColor: AppColors.success,
          ),
        ),
      ],
    );
  }
}

String _euro(double value) =>
    '${value.toStringAsFixed(2).replaceAll('.', ',')} €';

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/finance_models.dart';

/// SPEC-003 Consumption-vs-Asset Visual Gauge — the dashboard card of the
/// unique Savvy financial engine:
///  * "Verbrauchtes Tagesbudget" — food actually eaten today vs. the daily
///    allowance,
///  * "Aktueller Kühlschrank-Wert" — food value stored vs. this month's
///    asset purchases.
class ConsumptionAssetGauge extends StatelessWidget {
  const ConsumptionAssetGauge({
    super.key,
    required this.status,
    required this.efficiency,
  });

  final FinanceStatus status;
  final Efficiency efficiency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spentToday = efficiency.spentToday;
    final allowance = status.dailyAllowance;
    final consumedFraction =
        allowance <= 0 ? 1.0 : (spentToday / allowance).clamp(0.0, 1.0).toDouble();
    final overDaily = allowance > 0 && spentToday > allowance;

    final assetReference = status.assetPurchasesMonth > 0
        ? status.assetPurchasesMonth
        : status.inventoryAssetValue;
    final assetFraction = assetReference <= 0
        ? 0.0
        : (status.inventoryAssetValue / assetReference).clamp(0.0, 1.0).toDouble();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('VERBRAUCH VS. ASSET', style: theme.textTheme.labelMedium),
            const SizedBox(height: 16),
            _GaugeRow(
              label: 'Verbrauchtes Tagesbudget',
              valueText: '${spentToday.toStringAsFixed(2)} € '
                  'von ${allowance.toStringAsFixed(2)} €',
              fraction: consumedFraction,
              gradient: overDaily
                  ? const LinearGradient(
                      colors: [AppColors.warning, AppColors.error])
                  : AppColors.accentGradient,
            ),
            const SizedBox(height: 16),
            _GaugeRow(
              label: 'Aktueller Kühlschrank-Wert',
              valueText:
                  '${status.inventoryAssetValue.toStringAsFixed(2)} € gelagert',
              fraction: assetFraction,
              gradient: const LinearGradient(
                colors: [AppColors.secondaryAccent, AppColors.primaryAccent],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Einkäufe sind Assets, kein Verbrauch — dein Budget wird erst '
              'belastet, wenn du isst oder wegwirfst.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _GaugeRow extends StatelessWidget {
  const _GaugeRow({
    required this.label,
    required this.valueText,
    required this.fraction,
    required this.gradient,
  });

  final String label;
  final String valueText;
  final double fraction;
  final Gradient gradient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
            ),
            Text(valueText,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted)),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 10,
            child: Stack(
              children: [
                Container(color: AppColors.surfaceElevated),
                FractionallySizedBox(
                  widthFactor: fraction,
                  child: Container(
                    decoration: BoxDecoration(gradient: gradient),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


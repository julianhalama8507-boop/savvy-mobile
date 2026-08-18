import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/finance_models.dart';

/// SPEC-003 Waste Efficiency Meter — circular percentage score of consumed
/// vs. wasted food value (from `GET /finance/{ws}/efficiency-chart`).
///
/// **SPEC-011D CTO finding ("efficiency_chart") correction.** The backend
/// has no waste-tracking domain at all today, so
/// `efficiency.wasteTrackingAvailable` is currently always `false`. This
/// widget used to always render a colored ring at a derived 100% in that
/// case — technically "not fake data" (the field really is `1.0`), but
/// visually indistinguishable from a real, measured perfect score, which
/// is not truthful. Per the same "never dummy data" principle already
/// applied to `WgLedgerCard`'s settled state, this now shows an explicit
/// neutral "nicht erfasst" (not tracked) state instead of a colored
/// percentage ring whenever waste tracking isn't available, while still
/// showing the one figure that IS real: money actually spent.
class WasteEfficiencyMeter extends StatelessWidget {
  const WasteEfficiencyMeter({super.key, required this.efficiency});

  final Efficiency efficiency;

  @override
  Widget build(BuildContext context) {
    if (!efficiency.wasteTrackingAvailable) {
      return _NotTrackedCard(consumedEur: efficiency.consumedEur);
    }

    final theme = Theme.of(context);
    final pct = efficiency.efficiencyPct.clamp(0.0, 1.0).toDouble();
    final Color scoreColor = pct >= 0.9
        ? AppColors.success
        : pct >= 0.7
            ? AppColors.warning
            : AppColors.error;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              height: 88,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: pct,
                    strokeWidth: 8,
                    strokeCap: StrokeCap.round,
                    color: scoreColor,
                    backgroundColor: AppColors.surfaceElevated,
                  ),
                  Center(
                    child: Text(
                      '${(pct * 100).round()} %',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scoreColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('WASTE EFFICIENCY', style: theme.textTheme.labelMedium),
                  const SizedBox(height: 8),
                  _LegendRow(
                    color: AppColors.success,
                    label: 'Verzehrt',
                    value: '${efficiency.consumedEur.toStringAsFixed(2)} €',
                  ),
                  const SizedBox(height: 6),
                  _LegendRow(
                    color: AppColors.error,
                    label: 'Verschwendet',
                    value: '${efficiency.wastedEur.toStringAsFixed(2)} €',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Truthful neutral state shown while waste tracking doesn't exist in the
/// backend — no colored ring, no fabricated percentage, just the one real
/// figure available (money spent) and an honest "not tracked yet" label.
class _NotTrackedCard extends StatelessWidget {
  const _NotTrackedCard({required this.consumedEur});

  final double consumedEur;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              height: 88,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.surfaceElevated,
                ),
                child: Icon(
                  Icons.hourglass_empty_rounded,
                  color: AppColors.textMuted,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('WASTE EFFICIENCY', style: theme.textTheme.labelMedium),
                  const SizedBox(height: 8),
                  Text(
                    'Wird noch nicht erfasst',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _LegendRow(
                    color: AppColors.success,
                    label: 'Verzehrt',
                    value: '${consumedEur.toStringAsFixed(2)} €',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted)),
        ),
        Text(value,
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

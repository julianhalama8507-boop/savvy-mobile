import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/inventory_models.dart';

/// SPEC-003 Expiry Radar — horizontal carousel of items expiring within the
/// next 48 hours, with color-coded severity badges
/// (`success` → `warning` → `error`) and the fast-action CTA
/// "In heutiges Rezept einbauen".
class ExpiryRadarCard extends StatelessWidget {
  const ExpiryRadarCard({
    super.key,
    required this.radar,
    required this.onUseInTodaysRecipe,
  });

  final List<ExpiryRadarItem> radar;

  /// CTA callback — jumps to the Today recommendation.
  final ValueChanged<ExpiryRadarItem> onUseInTodaysRecipe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
        color: AppColors.warning.withValues(alpha: 0.08),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.radar_rounded,
                  size: 18, color: AppColors.warning),
              const SizedBox(width: 8),
              Text(
                'EXPIRY RADAR · NÄCHSTE 48H',
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: AppColors.warning),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 136,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: radar.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) => _RadarEntryCard(
                entry: radar[index],
                onUse: () => onUseInTodaysRecipe(radar[index]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadarEntryCard extends StatelessWidget {
  const _RadarEntryCard({required this.entry, required this.onUse});

  final ExpiryRadarItem entry;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final severity = entry.severity;
    final daysLabel = entry.days <= 0
        ? 'läuft heute ab'
        : entry.days == 1
            ? 'noch 1 Tag'
            : 'noch ${entry.days} Tage';

    return Container(
      width: 200,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              _SeverityBadge(severity: severity),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${entry.amount} · $daysLabel',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonal(
              onPressed: onUse,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                backgroundColor:
                    AppColors.primaryAccent.withValues(alpha: 0.16),
                foregroundColor: AppColors.primaryAccent,
                textStyle: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const FittedBox(
                child: Text('In heutiges Rezept einbauen'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SeverityBadge extends StatelessWidget {
  const _SeverityBadge({required this.severity});

  final ExpirySeverity severity;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: severity.color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        severity.label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: severity.color,
        ),
      ),
    );
  }
}

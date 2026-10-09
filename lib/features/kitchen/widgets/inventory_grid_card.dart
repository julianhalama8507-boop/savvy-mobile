import '../../../core/design/product_glyph.dart';
import 'package:flutter/material.dart';

import '../../../core/design/spacing.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/adaptive.dart';
import '../models/inventory_models.dart';
import 'inventory_price_label.dart';

/// SPEC-010 · The wide-screen (grid) representation of an inventory item.
///
/// On phones the Kitchen keeps the familiar full-width [InventoryTile] with
/// its swipe-to-consume / swipe-to-discard gestures (no regression). On large
/// phones, foldables and tablets the inventory becomes a responsive grid of
/// these compact cards — icon, title, quantity, expiry badge and value — with
/// every action still reachable: the consume / discard buttons replace the
/// swipe gestures, tap edits and long-press deletes.
class InventoryGridCard extends StatelessWidget {
  const InventoryGridCard({
    super.key,
    required this.item,
    required this.onConsume,
    required this.onDiscard,
    required this.onEdit,
    required this.onDelete,
    this.showOwnership = false,
    required this.currentUserId,
  });

  final InventoryItem item;
  final Future<bool> Function(InventoryItem item) onConsume;
  final Future<bool> Function(InventoryItem item) onDiscard;
  final void Function(InventoryItem item) onEdit;
  final void Function(InventoryItem item) onDelete;
  final bool showOwnership;
  final int currentUserId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color expiryColor = item.isExpired
        ? AppColors.error
        : item.isCritical
            ? AppColors.warning
            : AppColors.textMuted;
    // SPEC-011F: an item with no known expiry (e.g. transferred in from
    // Shopping) has an honest neutral label rather than a fabricated one.
    final String expiryLabel = !item.hasKnownExpiry
        ? 'kein Ablaufdatum'
        : item.isExpired
            ? 'abgelaufen'
            : item.daysUntilExpiry == 0
                ? 'läuft heute ab'
                : 'noch ${item.daysUntilExpiry} Tg.';

    return ResponsiveItemCard(
      icon: resolveProductGlyph(
        name: item.itemName,
        backendIcon: item.icon,
        category: item.category,
      ),
      accent: SavvyWorld.kitchen.accent,
      title: item.itemName,
      quantity: '${_trim(item.amount)} ${item.unit}',
      onTap: () => onEdit(item),
      onLongPress: () => onDelete(item),
      trailing: Align(
        alignment: Alignment.centerRight,
        child: Text(
          inventoryValueLabel(item),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: AppColors.textMuted, fontWeight: FontWeight.w700),
        ),
      ),
      badge: Wrap(
        spacing: Spacing.xs,
        runSpacing: Spacing.xs,
        children: [
          _Pill(label: expiryLabel, color: expiryColor),
          if (showOwnership)
            _Pill(
              label: item.ownership.label(currentUserId).toUpperCase(),
              color: item.ownership.isHouseholdOwned
                  ? AppColors.textMuted
                  : item.ownership.isMine(currentUserId)
                      ? SavvyWorld.kitchen.accent
                      : AppColors.warning,
            ),
        ],
      ),
      actions: Row(
        children: [
          Expanded(
            child: _CardAction(
              icon: Icons.restaurant_rounded,
              label: 'Verzehrt',
              color: AppColors.success,
              onTap: () => onConsume(item),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: _CardAction(
              icon: Icons.delete_sweep_rounded,
              label: 'Entsorgt',
              color: AppColors.error,
              onTap: () => onDiscard(item),
            ),
          ),
        ],
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: Corners.pillRadius,
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
          color: color,
        ),
      ),
    );
  }
}

class _CardAction extends StatelessWidget {
  const _CardAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(Corners.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Corners.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

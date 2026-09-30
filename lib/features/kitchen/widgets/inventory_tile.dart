import '../../../core/design/product_glyph.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../models/inventory_models.dart';
import 'inventory_price_label.dart';

/// One inventory row with SPEC-003 interactive swipe actions:
///  * swipe right → consume (`POST /inventory/{ws}/{id}/consume`),
///  * swipe left  → discard as waste (`POST /inventory/{ws}/{id}/discard`).
///
/// SPEC-005 adds:
///  * an ownership badge ("Ich" / "Haushalt" / flatmate name) whenever the
///    workspace is a shared household,
///  * tap → edit, long-press → delete (non-financial removal).
///
/// The tile never removes itself optimistically — [confirmDismiss] awaits the
/// backend mutation and the subsequent cross-domain refresh replaces the list
/// (Principle 3). This keeps the UI and the server perfectly in sync.
class InventoryTile extends StatelessWidget {
  const InventoryTile({
    super.key,
    required this.item,
    required this.onConsume,
    required this.onDiscard,
    this.onEdit,
    this.onDelete,
    this.pinned = false,
    this.showOwnership = false,
    required this.currentUserId,
  });

  final InventoryItem item;

  /// Must perform the consume mutation; return true when it succeeded.
  final Future<bool> Function(InventoryItem item) onConsume;

  /// Must perform the discard mutation; return true when it succeeded.
  final Future<bool> Function(InventoryItem item) onDiscard;

  /// Opens the edit sheet. Optional so existing call sites keep compiling.
  final void Function(InventoryItem item)? onEdit;

  /// Deletes the item without booking waste.
  final void Function(InventoryItem item)? onDelete;

  /// Pinned styling for ready-to-eat leftovers (meal prep).
  final bool pinned;

  /// Only true in a shared household — in single-user mode the badge would
  /// say "Ich" on every single row, which is pure noise.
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

    return Dismissible(
      key: ValueKey('inventory-${item.id}'),
      confirmDismiss: (direction) =>
          direction == DismissDirection.startToEnd
              ? onConsume(item)
              : onDiscard(item),
      background: const _SwipeBackground(
        alignment: Alignment.centerLeft,
        color: AppColors.success,
        icon: Icons.restaurant_rounded,
        label: 'Verzehrt',
      ),
      secondaryBackground: const _SwipeBackground(
        alignment: Alignment.centerRight,
        color: AppColors.error,
        icon: Icons.delete_sweep_rounded,
        label: 'Entsorgt',
      ),
      child: Card(
        shape: pinned
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: AppColors.secondaryAccent.withValues(alpha: 0.55),
                ),
              )
            : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onEdit == null ? null : () => onEdit!(item),
          onLongPress: onDelete == null ? null : () => onDelete!(item),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Text(
                  resolveProductGlyph(
                    name: item.itemName,
                    backendIcon: item.icon,
                    category: item.category,
                  ),
                  style: const TextStyle(fontSize: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item.itemName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (pinned) ...[
                            const SizedBox(width: 8),
                            const _Badge(
                              label: 'READY TO EAT',
                              color: AppColors.secondaryAccent,
                            ),
                          ],
                          if (showOwnership) ...[
                            const SizedBox(width: 8),
                            _OwnershipBadge(
                              ownership: item.ownership,
                              currentUserId: currentUserId,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_trim(item.amount)} ${item.unit} · $expiryLabel',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: expiryColor),
                      ),
                    ],
                  ),
                ),
                Text(
                  inventoryValueLabel(item),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: AppColors.textMuted),
                ),
                if (onEdit != null) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.edit_outlined,
                      size: 16, color: AppColors.textMuted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}

/// "Ich" / "Haushalt" / flatmate name — the answer to "wem gehört das?".
class _OwnershipBadge extends StatelessWidget {
  const _OwnershipBadge({
    required this.ownership,
    required this.currentUserId,
  });

  final ItemOwnership ownership;
  final int currentUserId;

  @override
  Widget build(BuildContext context) {
    final color = ownership.isHouseholdOwned
        ? AppColors.textMuted
        : ownership.isMine(currentUserId)
            ? AppColors.primaryAccent
            : AppColors.warning;

    return _Badge(
      label: ownership.label(currentUserId).toUpperCase(),
      color: color,
      icon: ownership.isPrivate ? Icons.lock_outline_rounded : null,
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final children = [
      Icon(icon, color: color, size: 22),
      const SizedBox(width: 8),
      Text(
        label,
        style: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    ];

    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: alignment == Alignment.centerLeft
            ? children
            : children.reversed.toList(),
      ),
    );
  }
}

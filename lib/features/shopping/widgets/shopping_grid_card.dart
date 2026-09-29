import 'package:flutter/material.dart';

import '../../../core/design/animation_system.dart';
import '../../../core/design/spacing.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/adaptive.dart';
import '../../household/models/household_models.dart';
import '../models/shopping_models.dart';

/// SPEC-010 · The wide-screen (grid) representation of a shopping item.
///
/// Phones keep the familiar full-width checkbox row (with its swipe-to-remove
/// gesture); large phones, foldables and tablets render a responsive grid of
/// these compact cards. Every action survives: a toggle circle checks / unchecks
/// (reversible, books nothing), the \"Gekauft\" button runs the fridge transfer,
/// tap opens the editor and long-press removes the row.
class ShoppingGridCard extends StatelessWidget {
  const ShoppingGridCard({
    super.key,
    required this.item,
    required this.household,
    required this.onToggle,
    required this.onPurchase,
    required this.onEdit,
    required this.onDelete,
  });

  final ShoppingItem item;
  final Household household;
  final ValueChanged<bool> onToggle;
  final VoidCallback onPurchase;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = SavvyWorld.shopping.accent;

    return ResponsiveItemCard(
      icon: _categoryGlyph(item.category),
      accent: accent,
      dimmed: item.checked,
      title: item.itemName,
      quantity: '${_quantityLabel(item)} · ${item.category}',
      quantitySecondary: _secondaryLabel(item),
      onTap: onEdit,
      onLongPress: onDelete,
      trailing: Align(
        alignment: Alignment.centerRight,
        child: Text(
          '${item.estPrice.toStringAsFixed(2)} €',
          style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted, fontWeight: FontWeight.w700),
        ),
      ),
      badge: !item.checked || household.isShared
          ? Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                if (!item.checked)
                  _Pill(
                    label: _sourceLabel(item),
                    color: _sourceColor(item),
                  ),
                if (item.isNeededToday && !item.checked)
                  const _Pill(label: 'HEUTE', color: AppColors.error),
                if (household.isShared)
                  _Pill(
                    label:
                        item.ownership.label(household.currentUserId).toUpperCase(),
                    color: item.ownership.isHouseholdOwned
                        ? AppColors.textMuted
                        : item.ownership.isMine(household.currentUserId)
                            ? accent
                            : AppColors.warning,
                  ),
              ],
            )
          : null,
      actions: Row(
        children: [
          PopOnChange(
            trigger: item.checked,
            child: _ToggleCircle(
              checked: item.checked,
              accent: accent,
              onTap: () => onToggle(!item.checked),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: onPurchase,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(40),
                padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
              ),
              icon: const Icon(Icons.shopping_basket_rounded, size: 16),
              label: const Text('Gekauft', overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  /// SPEC-013/017A/017B: distinguishes three cases —
  /// * a reserve contributes: "Pläne 400 g · Mindestbestand +200 g" (the
  ///   planned/intentional-reserve split; buy quantity moves to the second
  ///   line so this never reads as a single, unexplained bigger buy);
  /// * a known package with no reserve: "Benötigt 400 g · Kaufen 500 g"
  ///   (unchanged SPEC-017A copy);
  /// * neither: the plain buy quantity — no "Packungsgröße unbekannt"
  ///   clutter on the compact card (that detail lives in the edit sheet).
  static String _quantityLabel(ShoppingItem item) {
    if (item.hasReserveContribution) {
      return 'Pläne ${_trim(item.requiredAmount)} ${item.unit} · '
          'Mindestbestand +${_trim(item.reserveRequiredAmount)} ${item.unit}';
    }
    if (!item.hasKnownPackage) return '${_trim(item.amount)} ${item.unit}';
    return 'Benötigt ${_trim(item.requiredAmount)} ${item.unit} · '
        'Kaufen ${_trim(item.amount)} ${item.unit}';
  }

  /// The second compact line: the actual buy quantity plus, only when a
  /// real incidental package surplus remains, how much of it is
  /// unexplained-by-reserve leftover. Never labels an intentional reserve
  /// contribution as "bleiben übrig" (SPEC-017B).
  static String? _secondaryLabel(ShoppingItem item) {
    if (item.hasReserveContribution) {
      final buy = 'Kaufen ${_trim(item.amount)} ${item.unit}';
      if (!item.hasPackageSurplus) return buy;
      return '$buy · ${_trim(item.packageSurplus)} ${item.unit} bleiben durch Packungsgröße übrig';
    }
    if (item.hasPackageSurplus) {
      return '${_trim(item.packageSurplus)} ${item.unit} bleiben übrig';
    }
    return null;
  }

  /// POL-57 P2B: "why is this on my list?" — see `ShoppingItem.source`'s
  /// doc comment for how the underlying classification is derived.
  static String _sourceLabel(ShoppingItem item) => switch (item.source) {
        ShoppingItemSource.plannedMeal => 'PLAN',
        ShoppingItemSource.reserve => 'VORRAT',
        ShoppingItemSource.manual => 'MANUELL',
      };

  static Color _sourceColor(ShoppingItem item) => switch (item.source) {
        ShoppingItemSource.plannedMeal => AppColors.info,
        ShoppingItemSource.reserve => AppColors.warning,
        ShoppingItemSource.manual => AppColors.textMuted,
      };

  /// A small, safe category → glyph map with a neutral cart fallback.
  static String _categoryGlyph(String category) {
    final c = category.toLowerCase();
    if (c.contains('obst') || c.contains('gemüse')) return '🥦';
    if (c.contains('fleisch') || c.contains('fisch')) return '🍖';
    if (c.contains('käse') || c.contains('milch') || c.contains('molker')) {
      return '🧀';
    }
    if (c.contains('back') || c.contains('brot')) return '🥖';
    if (c.contains('getränk') || c.contains('wasser')) return '🥤';
    if (c.contains('tiefkühl') || c.contains('frost')) return '🧊';
    return '🛒';
  }
}

class _ToggleCircle extends StatelessWidget {
  const _ToggleCircle({
    required this.checked,
    required this.accent,
    required this.onTap,
  });

  final bool checked;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: checked ? accent.withValues(alpha: 0.18) : Colors.transparent,
            border: Border.all(
              color: checked ? accent : AppColors.border,
              width: 2,
            ),
          ),
          child: Icon(
            checked ? Icons.check_rounded : Icons.circle_outlined,
            size: checked ? 20 : 16,
            color: checked ? accent : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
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

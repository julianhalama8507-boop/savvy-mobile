import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/theme/app_colors.dart';
import '../../kitchen/models/inventory_models.dart';
import '../../kitchen/state/inventory_controller.dart';
import '../../shopping/models/shopping_models.dart';
import '../../shopping/state/shopping_controller.dart';

/// SPEC-003.1 — Live Embedded Lists vs. Static Counters.
///
/// The old integer counters on the *Expiry Radar* and *Shopping* tiles are
/// gone. Both tiles now embed compact, directly scrollable live lists that
/// feed straight from the domain controllers — every sync (Magic Tap,
/// checkout, quick add) is reflected instantly.

const double dashboardTileHeight = 196;

/// Shared tile chrome for the live dashboard tiles.
class _LiveTileShell extends StatelessWidget {
  const _LiveTileShell({
    required this.icon,
    required this.accent,
    required this.title,
    required this.onTap,
    required this.child,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: dashboardTileHeight,
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.border),
            ),
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: accent),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium
                            ?.copyWith(fontSize: 11, color: accent),
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        size: 16, color: AppColors.textMuted),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Expiry tile — item names with urgent, color-coded countdown badges.
class LiveExpiryTile extends ConsumerWidget {
  const LiveExpiryTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kitchen = ref.watch(inventoryControllerProvider);

    return _LiveTileShell(
      icon: Icons.radar_rounded,
      accent: AppColors.warning,
      title: 'EXPIRY RADAR',
      onTap: () =>
          ref.read(selectedTabProvider.notifier).select(SavvyTab.kitchen),
      child: kitchen.when(
        skipLoadingOnRefresh: true,
        loading: () => const _TileLoading(),
        error: (_, __) => const _TileMessage('Küche offline — Tab prüfen.'),
        data: (data) {
          if (data.radar.isEmpty) {
            return const _TileMessage('Nichts läuft in den nächsten 48h ab. 🎉');
          }
          final entries = [...data.radar]..sort((a, b) => a.days - b.days);
          return _FadeInList(
            itemCount: entries.length,
            itemBuilder: (context, index) =>
                _ExpiryRow(entry: entries[index]),
          );
        },
      ),
    );
  }
}

class _ExpiryRow extends StatelessWidget {
  const _ExpiryRow({required this.entry});

  final ExpiryRadarItem entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final severity = entry.severity;
    final badge = entry.days <= 0
        ? 'Heute'
        : entry.days == 1
            ? '1 Tag'
            : '${entry.days} Tage';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: severity.color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border:
                  Border.all(color: severity.color.withValues(alpha: 0.45)),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: severity.color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shopping tile — needed items grouped by supermarket categories.
class LiveShoppingTile extends ConsumerWidget {
  const LiveShoppingTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shopping = ref.watch(shoppingControllerProvider);

    return _LiveTileShell(
      icon: Icons.shopping_cart_rounded,
      accent: AppColors.secondaryAccent,
      title: 'EINKAUF',
      onTap: () =>
          ref.read(selectedTabProvider.notifier).select(SavvyTab.shopping),
      child: shopping.when(
        skipLoadingOnRefresh: true,
        loading: () => const _TileLoading(),
        error: (_, __) => const _TileMessage('Einkauf offline — Tab prüfen.'),
        data: (data) {
          final open =
              data.items.where((i) => !i.checked).toList(growable: false);
          if (open.isEmpty) {
            return const _TileMessage('Liste leer — alles im Haus. ✓');
          }
          final groups = _groupByCategory(open);
          final rows = <Widget>[];
          for (final group in groups) {
            rows.add(_CategoryHeader(label: group.$1));
            for (final item in group.$2) {
              rows.add(_ShoppingRow(item: item));
            }
          }
          return _FadeInList(
            itemCount: rows.length,
            itemBuilder: (context, index) => rows[index],
          );
        },
      ),
    );
  }

  /// Groups open items by their supermarket category, keeping the category
  /// order stable (order of first occurrence in the backend-sorted list).
  static List<(String, List<ShoppingItem>)> _groupByCategory(
      List<ShoppingItem> items) {
    final map = <String, List<ShoppingItem>>{};
    for (final item in items) {
      final key = item.category.isEmpty ? 'Sonstiges' : item.category;
      map.putIfAbsent(key, () => <ShoppingItem>[]).add(item);
    }
    return [for (final e in map.entries) (e.key, e.value)];
  }
}

class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5, top: 2),
      child: Text(
        label.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 9.5,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w800,
          color: AppColors.textMuted,
        ),
      ),
    );
  }
}

class _ShoppingRow extends StatelessWidget {
  const _ShoppingRow({required this.item});

  final ShoppingItem item;

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: const BoxDecoration(
              color: AppColors.secondaryAccent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              item.itemName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '${_trim(item.amount)} ${item.unit}',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

/// Compact scrollable list with a subtle staggered fade/slide entrance.
class _FadeInList extends StatelessWidget {
  const _FadeInList({required this.itemCount, required this.itemBuilder});

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    // The tile has a fixed height (dashboardTileHeight) that is not a
    // multiple of the row height, so without bottom padding the last row is
    // always sliced through the middle of its glyphs — even at rest, with
    // the list scrolled to the top. The padding lets the final row scroll
    // fully clear; the fade makes a partially visible row read as "there is
    // more below" instead of as a rendering fault.
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.86, 1.0],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 10),
        physics: const ClampingScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          final delayMs = 40 * (index < 8 ? index : 8);
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 260 + delayMs),
            curve: Curves.easeOutCubic,
            builder: (context, t, child) => Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, 8 * (1 - t)),
                child: child,
              ),
            ),
            child: itemBuilder(context, index),
          );
        },
      ),
    );
  }
}

class _TileLoading extends StatelessWidget {
  const _TileLoading();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < 3; i++) ...[
          Container(
            height: 12,
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ],
      ],
    );
  }
}

class _TileMessage extends StatelessWidget {
  const _TileMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Text(
        message,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: AppColors.textMuted),
      ),
    );
  }
}

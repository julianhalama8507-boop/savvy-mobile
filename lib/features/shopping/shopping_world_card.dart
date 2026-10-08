import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_card_chrome.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import 'models/northstar_shopping_models.dart';
import 'northstar_shopping_screen.dart';
import 'shopping_urgency.dart';
import 'state/northstar_shopping_controller.dart';

export 'shopping_urgency.dart';

/// How many of the most important items the compact card lists.
const int shoppingCompactItemLimit = 5;


/// Number of projection items the backend marks as needed TODAY. Never a
/// derived or estimated number.
int shoppingTodayCount(NorthstarShoppingProjection projection) =>
    projection.items
        .where((i) => i.urgency == NorthstarShoppingUrgency.today)
        .length;

/// "Heute benötigt: 3 Zutaten" - the line directly beneath the card title.
String shoppingTodayNeedText(int count) => switch (count) {
  0 => 'Heute benötigt: keine Zutaten',
  1 => 'Heute benötigt: 1 Zutat',
  _ => 'Heute benötigt: $count Zutaten',
};

/// The most important items first (backend urgency order; ties keep the
/// backend order), limited to [limit].
List<NorthstarProjectionItem> shoppingTopItems(
  NorthstarShoppingProjection projection, {
  int limit = shoppingCompactItemLimit,
}) {
  final indexed = [
    for (var i = 0; i < projection.items.length; i++) (i, projection.items[i]),
  ]..sort((a, b) {
    final byUrgency = a.$2.urgency.index.compareTo(b.$2.urgency.index);
    return byUrgency != 0 ? byUrgency : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed.take(limit)) e.$2];
}

/// SHOPPING ("EINKAUF"): the second World Card, compact form. It reads the
/// same `northstarShoppingControllerProvider` as the fullscreen screen - no
/// state of its own.
class ShoppingWorldCard extends ConsumerWidget {
  const ShoppingWorldCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(northstarShoppingControllerProvider);
    final controller = ref.read(northstarShoppingControllerProvider.notifier);
    final accent = SavvyWorld.shopping.accent;
    final projection = state.projection.valueOrNull;
    final theme = Theme.of(context);

    final Widget body;
    if (projection != null) {
      body = _CompactBody(projection: projection, state: state);
    } else if (state.projection.hasError) {
      body = WorldCardRetry(
        message: 'Der Einkauf konnte nicht geladen werden.',
        onRetry: controller.refresh,
      );
    } else {
      body = const WorldCardSkeleton(label: 'Einkauf wird geladen');
    }

    return WorldCardFrame(
      key: const Key('shopping-world-card'),
      accent: accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The header's own context lives INSIDE the card frame, so the fullscreen
          // route can grow out of exactly this card's rectangle.
          Builder(
            builder:
                (headerContext) => WorldCardHeader(
                  title: 'Einkauf',
                  expanded: false,
                  toggleKey: const Key('shopping-fullscreen-button'),
                  onToggle: () => openShoppingFullscreen(headerContext),
                ),
          ),
          if (projection != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  if (shoppingTodayCount(projection) > 0) ...[
                    ExcludeSemantics(
                      child: Icon(
                        shoppingUrgencyIcon(NorthstarShoppingUrgency.today),
                        key: const Key('shopping-today-icon'),
                        size: 18,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      shoppingTodayNeedText(shoppingTodayCount(projection)),
                      key: const Key('shopping-today-count'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color:
                            shoppingTodayCount(projection) > 0
                                ? AppColors.textPrimary
                                : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 8),
          Expanded(child: SingleChildScrollView(child: body)),
        ],
      ),
    );
  }
}

class _CompactBody extends StatelessWidget {
  const _CompactBody({required this.projection, required this.state});

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (projection.items.isEmpty) {
      return Column(
        key: const Key('shopping-compact-empty'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                color: SavvyWorld.shopping.accent,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Alles da.',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Aktuell fehlt nichts.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
        ],
      );
    }

    final top = shoppingTopItems(projection);
    final hidden = projection.items.length - top.length;
    final selected = state.selectedItems.length;
    final total = projection.totalEstimatedCost;
    final summary = StringBuffer('${projection.items.length} Artikel offen');
    if (selected > 0) summary.write(' · $selected ausgewählt');
    if (total != null) {
      summary.write(' · Geschätzt ${formatShoppingPrice(total)}');
    } else if (!projection.estimatedCostComplete) {
      summary.write(' · Preis teils unbekannt');
    }
    if (state.scope == NorthstarShoppingScope.household) {
      summary.write(' · Haushalt');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in top) _CompactRow(item: item),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TextButton(
              key: const Key('shopping-more-items'),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.zero,
              ),
              onPressed: () => openShoppingFullscreen(context),
              child: Text('+$hidden weitere im Vollbild'),
            ),
          ),
        const SizedBox(height: 10),
        Text(
          summary.toString(),
          key: const Key('shopping-summary'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _CompactRow extends StatelessWidget {
  const _CompactRow({required this.item});

  final NorthstarProjectionItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = shoppingUrgencyColor(item.urgency);
    return Padding(
      key: Key('shopping-compact-row-${item.projectionKey}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            key: Key('shopping-urgency-${item.projectionKey}'),
            width: 4,
            height: 38,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  shoppingProcurementText(item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: shoppingUrgencySemantics(item.urgency),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Icon(
                shoppingUrgencyIcon(item.urgency),
                key: Key('shopping-urgency-icon-${item.projectionKey}'),
                size: 20,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_shell.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import 'models/northstar_shopping_models.dart';
import 'state/northstar_shopping_controller.dart';

/// Formats a backend quantity: whole numbers without decimals.
String formatShoppingAmount(double value) {
  final rounded =
      value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return rounded.replaceAll('.', ',');
}

/// Formats a backend price. Callers must handle `null` themselves — an
/// unknown price is never rendered as zero.
String formatShoppingPrice(double value) =>
    '${value.toStringAsFixed(2).replaceAll('.', ',')} €';

/// The Shopping world (yellow): the backend's Northstar projection of what
/// is still needed, grouped by backend urgency, with exact buy amounts and
/// package info. No legacy list, no client-side planning.
class NorthstarShoppingScreen extends ConsumerWidget {
  const NorthstarShoppingScreen({super.key});

  static const _groups = <(NorthstarShoppingUrgency, String)>[
    (NorthstarShoppingUrgency.today, 'Heute'),
    (NorthstarShoppingUrgency.tomorrow, 'Morgen'),
    (NorthstarShoppingUrgency.later, 'Später'),
    (NorthstarShoppingUrgency.unscheduled, 'Ohne Termin'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(northstarShoppingControllerProvider);
    final controller = ref.read(northstarShoppingControllerProvider.notifier);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Einkauf',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _ScopeControl(
                scope: state.scope,
                onChanged: controller.setScope,
              ),
            ),
            Expanded(
              child: AsyncView<NorthstarShoppingProjection>(
                value: state.projection,
                onRetry: controller.refresh,
                builder:
                    (context, projection) => WorldRefresh(
                      world: SavvyWorld.shopping,
                      onRefresh: controller.refresh,
                      child:
                          projection.items.isEmpty
                              ? const _EmptyShopping()
                              : _ProjectionList(
                                projection: projection,
                                state: state,
                                onToggle: controller.toggleSelected,
                              ),
                    ),
              ),
            ),
            if (state.projection.valueOrNull case final projection?)
              if (projection.items.isNotEmpty)
                _Footer(
                  projection: projection,
                  state: state,
                  onFinish: controller.finish,
                ),
          ],
        ),
      ),
    );
  }
}

class _ScopeControl extends StatelessWidget {
  const _ScopeControl({required this.scope, required this.onChanged});

  final NorthstarShoppingScope scope;
  final ValueChanged<NorthstarShoppingScope> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<NorthstarShoppingScope>(
      key: const Key('northstar-scope-control'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: NorthstarShoppingScope.personal,
          label: Text('Ich', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        ButtonSegment(
          value: NorthstarShoppingScope.household,
          label: Text('Haushalt', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
      selected: {scope},
      onSelectionChanged: (s) => onChanged(s.first),
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected)
                  ? AppColors.background
                  : AppColors.textPrimary,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected)
                  ? SavvyWorld.shopping.accent
                  : Colors.transparent,
        ),
      ),
    );
  }
}

class _EmptyShopping extends StatelessWidget {
  const _EmptyShopping();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 48),
        Icon(
          Icons.check_circle_outline_rounded,
          size: 48,
          color: SavvyWorld.shopping.accent,
        ),
        const SizedBox(height: 12),
        Text(
          'Alles da.',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          'Aktuell fehlt nichts.',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

class _ProjectionList extends StatelessWidget {
  const _ProjectionList({
    required this.projection,
    required this.state,
    required this.onToggle,
  });

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final (urgency, label) in NorthstarShoppingScreen._groups) {
      final rows = projection.items.where((i) => i.urgency == urgency).toList();
      if (rows.isEmpty) continue;
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 0.8,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
            ),
          ),
        ),
      );
      for (final item in rows) {
        children.add(
          _ProjectionRow(
            item: item,
            selected: state.selectedKeys.contains(item.projectionKey),
            enabled: !state.finishing,
            onToggle: () => onToggle(item.projectionKey),
          ),
        );
      }
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: children,
    );
  }
}

class _ProjectionRow extends StatelessWidget {
  const _ProjectionRow({
    required this.item,
    required this.selected,
    required this.enabled,
    required this.onToggle,
  });

  final NorthstarProjectionItem item;
  final bool selected;
  final bool enabled;
  final VoidCallback onToggle;

  String get _packageInfo {
    final size = item.packageSize;
    final count = item.packagesToBuy;
    if (size == null || count == null) return '';
    final unit = item.packageUnit ?? item.unit;
    return '$count × ${formatShoppingAmount(size)} $unit';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = SavvyWorld.shopping.accent;
    final price = item.estimatedTotalPrice;
    final package = _packageInfo;
    return Semantics(
      container: true,
      child: Card(
        key: Key('northstar-row-${item.projectionKey}'),
        margin: const EdgeInsets.only(bottom: 8),
        color: AppColors.surface,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onToggle : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: selected,
                  activeColor: accent,
                  checkColor: AppColors.background,
                  onChanged: enabled ? (_) => onToggle() : null,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          item.displayName,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${formatShoppingAmount(item.buyAmount)} ${item.unit}'
                        '${package.isEmpty ? '' : ' · $package'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                      if (item.householdTag)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Haushalt',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 96),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12, right: 4),
                    child: Text(
                      price == null
                          ? 'Preis unbekannt'
                          : formatShoppingPrice(price),
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color:
                            price == null
                                ? AppColors.textMuted
                                : AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.projection,
    required this.state,
    required this.onFinish,
  });

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;
  final Future<bool> Function() onFinish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = projection.totalEstimatedCost;
    final selected = state.selectedItems.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (total != null)
            Text(
              'Geschätzt: ${formatShoppingPrice(total)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            )
          else if (!projection.estimatedCostComplete)
            Text(
              'Preis für einige Artikel unbekannt',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          if (state.finishError != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                state.finishError!,
                key: const Key('northstar-finish-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            ),
          if (selected > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton(
                key: const Key('northstar-finish-button'),
                style: FilledButton.styleFrom(
                  backgroundColor: SavvyWorld.shopping.accent,
                  foregroundColor: AppColors.background,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: state.finishing ? null : () => onFinish(),
                child:
                    state.finishing
                        ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                        : Text('Einkauf abschließen ($selected)'),
              ),
            ),
        ],
      ),
    );
  }
}

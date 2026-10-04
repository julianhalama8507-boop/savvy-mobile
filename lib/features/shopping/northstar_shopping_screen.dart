import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/motion.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_surface_card.dart';
import '../purchases/widgets/purchase_capture_screen.dart';
import '../today/state/today_controller.dart';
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

  Future<void> _capture(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const PurchaseCaptureScreen()),
    );
    // A confirmed purchase changed stock and Needs; an abandoned draft did
    // not, and the refresh is then a harmless re-read.
    await ref.read(northstarShoppingControllerProvider.notifier).refresh();
    if (ref.exists(todayControllerProvider)) {
      await ref.read(todayControllerProvider.notifier).refresh();
    }
  }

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
                  // Receipt / barcode capture: the one way purchases enter
                  // the system. The backend confirms stock, price truth and
                  // the Needs projection; this only refreshes afterwards.
                  IconButton(
                    key: const Key('shopping-capture'),
                    tooltip: 'Einkauf erfassen',
                    icon: const Icon(Icons.document_scanner_outlined),
                    onPressed: () => _capture(context, ref),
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
            if (state.projection.valueOrNull case final projection?)
              if (projection.timing case final timing?)
                if (timing.hasRecommendation && projection.items.isNotEmpty)
                  _TimingLine(timing: timing),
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

/// The recommended shopping day. Opening hours are stated only when the
/// backend knows them; `unknown` is shown as "nicht geprüft", never guessed.
class _TimingLine extends StatelessWidget {
  const _TimingLine({required this.timing});

  final NorthstarShoppingTiming timing;

  static const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  static String _day(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${_weekdays[d.weekday - 1]}, ${d.day}.${d.month}.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = _day(timing.recommendedDate!);
    final headline = timing.basis == 'overdue_today'
        ? 'Heute einkaufen – Bedarf ist fällig'
        : 'Empfohlen: $date';
    final availability = switch (timing.storeAvailability) {
      'open' => 'Geschäfte haben geöffnet.',
      'closed' => 'Geschäfte haben geschlossen.',
      _ => 'Öffnungszeiten nicht geprüft.',
    };
    return Padding(
      key: const Key('shopping-timing'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.event_available_rounded, size: 18, color: SavvyWorld.shopping.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: headline,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: '  $availability',
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                ],
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact premium switch: a sliding accent thumb behind two labelled
/// segments. Selected state is also carried by weight and semantics, not by
/// colour alone.
class _ScopeControl extends StatelessWidget {
  const _ScopeControl({required this.scope, required this.onChanged});

  final NorthstarShoppingScope scope;
  final ValueChanged<NorthstarShoppingScope> onChanged;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = SavvyWorld.shopping.accent;
    final household = scope == NorthstarShoppingScope.household;

    Widget segment(NorthstarShoppingScope value, String label) {
      final selected = scope == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          excludeSemantics: true,
          onTap: () => _select(value),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _select(value),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected
                      ? AppColors.background
                      : AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('northstar-scope-control'),
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: reduceMotion ? Duration.zero : Motion.standard,
            curve: Motion.emphasizedCurve,
            alignment: household ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.3),
                      blurRadius: 10,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              segment(NorthstarShoppingScope.personal, 'Ich'),
              segment(NorthstarShoppingScope.household, 'Haushalt'),
            ],
          ),
        ],
      ),
    );
  }

  void _select(NorthstarShoppingScope value) {
    if (value == scope) return;
    HapticFeedback.selectionClick();
    onChanged(value);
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
      final rows = projection.items
          .where((i) => i.urgency == urgency)
          .toList();
      if (rows.isEmpty) continue;
      children.add(_GroupHeader(
        label: label,
        emphasized: urgency == NorthstarShoppingUrgency.today,
      ));
      for (final item in rows) {
        children.add(
          _ProjectionRow(
            item: item,
            selected: state.selectedKeys.contains(item.projectionKey),
            enabled: !state.finishing,
            onToggle: () {
              HapticFeedback.selectionClick();
              onToggle(item.projectionKey);
            },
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

/// Quiet urgency hierarchy: "Heute" carries the shopping accent, the rest
/// stay muted; a hairline closes each header.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label, required this.emphasized});

  final String label;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Row(
        children: [
          Flexible(
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w800,
                color: emphasized
                    ? SavvyWorld.shopping.accent
                    : AppColors.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Divider(height: 1, thickness: 1, color: AppColors.border),
          ),
        ],
      ),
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
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: WorldSurfaceCard(
          key: Key('northstar-row-${item.projectionKey}'),
          accent: accent,
          selected: selected,
          padding: EdgeInsets.zero,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: enabled ? onToggle : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PopOnChange(
                    trigger: selected,
                    maxScale: 1.08,
                    child: Checkbox(
                      value: selected,
                      activeColor: accent,
                      checkColor: AppColors.background,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      onChanged: enabled ? (_) => onToggle() : null,
                    ),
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
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (item.householdTag)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _HouseholdBadge(accent: accent),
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
                          fontWeight: price == null
                              ? FontWeight.w500
                              : FontWeight.w700,
                          color: price == null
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
      ),
    );
  }
}

class _HouseholdBadge extends StatelessWidget {
  const _HouseholdBadge({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.home_rounded, size: 12, color: accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Haushalt',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: accent),
            ),
          ),
        ],
      ),
    );
  }
}

/// Anchored checkout footer: always below the list (never over content), with
/// the finish action sliding in once rows are selected.
class _Footer extends StatelessWidget {
  const _Footer({
    required this.projection,
    required this.state,
    required this.onFinish,
  });

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;
  final Future<bool> Function() onFinish;

  Future<void> _finish(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await onFinish();
    if (!ok) return;
    // One-shot confirmation of the backend-accepted Finish — no receipt state.
    HapticFeedback.lightImpact();
    messenger.showSnackBar(
      const SnackBar(content: Text('Einkauf abgeschlossen.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = SavvyWorld.shopping.accent;
    final total = projection.totalEstimatedCost;
    final selected = state.selectedItems.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(
          top: BorderSide(
            color: selected > 0
                ? accent.withValues(alpha: 0.45)
                : AppColors.border,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 14,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: _MaybeAnimatedSize(
        enabled: !reduceMotion,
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
                    backgroundColor: accent,
                    foregroundColor: AppColors.background,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  onPressed: state.finishing ? null : () => _finish(context),
                  child: state.finishing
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
      ),
    );
  }
}

/// Grows the footer upward (the action at the bottom stays on screen) with the
/// shared motion timing; under reduced motion it is a plain, instant child.
class _MaybeAnimatedSize extends StatelessWidget {
  const _MaybeAnimatedSize({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return AnimatedSize(
      duration: Motion.standard,
      curve: Motion.emphasizedCurve,
      alignment: Alignment.bottomCenter,
      child: child,
    );
  }
}

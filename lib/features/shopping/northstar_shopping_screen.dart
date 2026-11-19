import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;

import '../../app/world_card_chrome.dart';
import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/motion.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_surface_card.dart';
import '../auth/state/session_controller.dart';
import '../capture/capture_navigation.dart';
import 'models/northstar_shopping_models.dart';
import 'shopping_urgency.dart';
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

/// How a row is BOUGHT, in human package language - the backend decided the
/// numbers, this only words them:
///  * a missing spice / pantry item -> "1 Packung" (one container; its size
///    is unknown and never invented),
///  * a product with a CONFIRMED package -> "2 × 500 g",
///  * anything else -> the backend's human-rounded buy amount ("450 g").
String shoppingProcurementText(NorthstarProjectionItem item) {
  if (item.presenceOnly) return '1 Packung';
  final size = item.packageSize;
  final count = item.packagesToBuy;
  if (size != null && count != null) {
    return '$count × ${formatShoppingAmount(size)} '
        '${item.packageUnit ?? item.unit}';
  }
  return '${formatShoppingAmount(item.buyAmount)} ${item.unit}';
}

/// The demand behind a packaged row ("Bedarf 450 g"), shown separately from
/// what is bought. `null` when it would only repeat the purchase amount or
/// when the row is a presence row (its culinary amount is not a purchase
/// fact). Rounded UP to a whole unit: a need is never shown as "449,6 g".
String? shoppingNeedText(NorthstarProjectionItem item) {
  if (item.presenceOnly || !item.hasConfirmedPackage) return null;
  final need = item.remainingAmount.ceilToDouble();
  if (need <= 0 || need == item.buyAmount) return null;
  return 'Bedarf ${formatShoppingAmount(need)} ${item.unit}';
}

/// Parses a price the user typed ("3,49", "3.49", "3"). `null` for anything
/// that is not a plain non-negative amount - nothing is guessed.
double? parseShoppingPrice(String raw) {
  final text = raw.trim().replaceAll('€', '').trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,5}(\.\d{1,2})?$').hasMatch(text)) return null;
  return double.tryParse(text);
}

/// Opens the fullscreen form of the Shopping World Card.
Future<void> openShoppingFullscreen(BuildContext context) =>
    openWorldCardFullscreen<void>(
      context,
      routeName: 'nested/shopping-fullscreen',
      world: SavvyWorld.shopping,
      builder: (_) => const NorthstarShoppingScreen(),
    );

/// The fullscreen form of the Shopping World Card (yellow): the backend's
/// Northstar projection of what is still needed, grouped by backend urgency,
/// with exact buy amounts and package info. No legacy list, no client-side
/// planning. It reads the same controller as the compact card.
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
    // Only used to word "Ich" vs "Haushalt" on the entries of an aggregated
    // row; absent (no session) it simply is not worded as "Ich".
    final viewerId = ref.watch(sessionControllerProvider).valueOrNull?.userId;

    return WorldCardFullscreenPage(
      accent: SavvyWorld.shopping.accent,
      framePadding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(WorldCardFrame.radius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
              child: WorldCardHeader(
                title: 'Einkauf',
                expanded: true,
                toggleKey: const Key('shopping-collapse-button'),
                onToggle: () => Navigator.of(context).maybePop(),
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
                                onConfirmPrice:
                                    (key, total, isFood) => controller
                                        .setConfirmedTotal(key, total, isFood: isFood),
                                viewerId: viewerId,
                                onRemove:
                                    (item) => _removeItem(
                                      context,
                                      controller,
                                      item,
                                      viewerId: viewerId,
                                    ),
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
                  lastFinish:
                      () =>
                          ref
                              .read(northstarShoppingControllerProvider)
                              .lastFinish,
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
    final headline =
        timing.basis == 'overdue_today'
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
          Icon(
            Icons.event_available_rounded,
            size: 18,
            color: SavvyWorld.shopping.accent,
          ),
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
                  color:
                      selected ? AppColors.background : AppColors.textPrimary,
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

/// One entry of an AGGREGATED row (a Need) the person may explicitly pick to
/// remove, with the only facts shown about it: amount, unit and whose it is.
class RemovalChoice {
  const RemovalChoice({required this.allocation, required this.label});
  final ProjectionAllocation allocation;
  final String label;
}

/// How an entry of an aggregated row is told apart: "2000 ml · Haushalt",
/// "500 g · Ich". Only the amount (as shown), the unit and the ownership - no
/// name, no origin, nothing about another member. A presence need ("a spice is
/// missing") has no purchase amount of its own and reads "fehlt".
String removalEntryLabel(ProjectionAllocation a, {required int? viewerId}) {
  final who =
      a.ownerId == null ? 'Haushalt' : (a.ownerId == viewerId ? 'Ich' : 'Mitglied');
  final what =
      a.presence ? 'fehlt' : '${formatShoppingAmount(a.amount)} ${a.unit}';
  return '$what · $who';
}

/// The entries of an aggregated row the person may pick from: only those the
/// backend marks removable (never a plan/recipe-derived Need, never another
/// member's) AND that can be told apart from every other removable entry. Two
/// entries that read the same would force a guess which one is meant - such
/// entries are not offered ([hiddenIndistinguishable]), none is ever chosen
/// for the person.
({List<RemovalChoice> choices, bool hiddenIndistinguishable}) removalChoices(
  NorthstarProjectionItem item, {
  required int? viewerId,
}) {
  final byLabel = <String, List<ProjectionAllocation>>{};
  for (final a in item.allocations.where((a) => a.removable)) {
    byLabel.putIfAbsent(removalEntryLabel(a, viewerId: viewerId), () => []).add(a);
  }
  final choices = <RemovalChoice>[
    for (final e in byLabel.entries)
      if (e.value.length == 1)
        RemovalChoice(allocation: e.value.single, label: e.key),
  ];
  return (
    choices: choices,
    hiddenIndistinguishable: byLabel.values.any((v) => v.length > 1),
  );
}

/// Whether a "Entfernen" may be offered on this row:
///  * a row made of EXACTLY ONE Need: when the backend says the person may
///    remove it (an open manual Need, the household's or their own);
///  * an aggregated row (several Needs): when at least one entry can be picked
///    explicitly (see [removalChoices]). Which one is always the person's
///    decision.
bool canRemoveRow(NorthstarProjectionItem item, {int? viewerId}) =>
    item.allocations.length == 1
        ? item.allocations.single.removable
        : removalChoices(item, viewerId: viewerId).choices.isNotEmpty;

/// Asks (for an aggregated row: which entry), then removes the chosen Need
/// through the existing command. Only a real cancellation is reported as
/// removed; a refusal or a failure is shown as exactly that.
Future<void> _removeItem(
  BuildContext context,
  NorthstarShoppingController controller,
  NorthstarProjectionItem item, {
  required int? viewerId,
}) async {
  if (!canRemoveRow(item, viewerId: viewerId)) return;
  final String needId;
  String? entryLabel;
  if (item.allocations.length == 1) {
    needId = item.allocations.single.needId;
  } else {
    final picks = removalChoices(item, viewerId: viewerId);
    final picked = await showDialog<RemovalChoice>(
      context: context,
      builder:
          (dialogContext) => SimpleDialog(
            title: Text('Welchen Eintrag entfernen? („${item.displayName}“)'),
            children: [
              for (final choice in picks.choices)
                SimpleDialogOption(
                  key: Key('northstar-remove-pick-${choice.allocation.needId}'),
                  onPressed: () => Navigator.of(dialogContext).pop(choice),
                  child: Text(choice.label),
                ),
              if (picks.hiddenIndistinguishable)
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 8, 24, 8),
                  child: Text(
                    'Gleich aussehende Einträge lassen sich hier nicht einzeln entfernen.',
                    key: Key('northstar-remove-indistinguishable'),
                  ),
                ),
              SimpleDialogOption(
                key: const Key('northstar-remove-pick-cancel'),
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Abbrechen'),
              ),
            ],
          ),
    );
    if (picked == null) return;
    needId = picked.allocation.needId;
    entryLabel = picked.label;
  }
  if (!context.mounted) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: const Text('Entfernen?'),
          content: Text(
            entryLabel == null
                ? '„${item.displayName}“ von der Einkaufsliste entfernen?'
                : '„${item.displayName}“ ($entryLabel) von der Einkaufsliste entfernen?',
          ),
          actions: [
            TextButton(
              key: const Key('northstar-remove-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              key: const Key('northstar-remove-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Entfernen'),
            ),
          ],
        ),
  );
  if (confirmed != true) return;
  final outcome = await controller.removeNeed(needId);
  if (!context.mounted) return;
  final (message, failed) = switch (outcome) {
    NorthstarRemoved() => ('„${item.displayName}“ entfernt.', false),
    NorthstarRemoveRefused(:final message) => (message, true),
    NorthstarRemoveFailed(:final message) => (message, true),
  };
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: failed ? AppColors.error : null,
    ),
  );
}

class _ProjectionList extends StatelessWidget {
  const _ProjectionList({
    required this.projection,
    required this.state,
    required this.onToggle,
    required this.onConfirmPrice,
    required this.onRemove,
    required this.viewerId,
  });

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;
  final ValueChanged<String> onToggle;
  final void Function(String projectionKey, double? total, bool? isFood)
  onConfirmPrice;
  final ValueChanged<NorthstarProjectionItem> onRemove;
  final int? viewerId;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final (urgency, label) in NorthstarShoppingScreen._groups) {
      final rows = projection.items.where((i) => i.urgency == urgency).toList();
      if (rows.isEmpty) continue;
      children.add(
        _GroupHeader(
          label: label,
          icon: shoppingUrgencyIcon(urgency),
          emphasized: urgency == NorthstarShoppingUrgency.today,
        ),
      );
      for (final item in rows) {
        children.add(
          _ProjectionRow(
            item: item,
            selected: state.selectedKeys.contains(item.projectionKey),
            enabled: !state.finishing,
            confirmedTotal: state.confirmedTotals[item.projectionKey],
            foodChoice: state.foodChoices[item.projectionKey],
            onToggle: () {
              HapticFeedback.selectionClick();
              onToggle(item.projectionKey);
            },
            onConfirmPrice:
                (total, isFood) =>
                    onConfirmPrice(item.projectionKey, total, isFood),
            onRemove:
                canRemoveRow(item, viewerId: viewerId)
                    ? () => onRemove(item)
                    : null,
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
/// stay muted; a hairline closes each header. The icon is the same semantic
/// status icon the compact card uses.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.label,
    required this.icon,
    required this.emphasized,
  });

  final String label;
  final IconData icon;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(
              icon,
              size: 14,
              color:
                  emphasized ? SavvyWorld.shopping.accent : AppColors.textMuted,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w800,
                color:
                    emphasized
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
    required this.confirmedTotal,
    required this.foodChoice,
    required this.onToggle,
    required this.onConfirmPrice,
    this.onRemove,
  });

  final NorthstarProjectionItem item;
  final bool selected;
  final bool enabled;

  /// What the user confirmed they paid for this row, or `null`.
  final double? confirmedTotal;

  /// The person's "Lebensmittel? Ja / Nein" for this trip, or `null`.
  final bool? foodChoice;
  final VoidCallback onToggle;
  final void Function(double? total, bool? isFood) onConfirmPrice;

  /// Non-null only when the row may offer "Entfernen" (see [canRemoveRow]):
  /// one removable Need, or an aggregated row with an entry the person can
  /// pick explicitly.
  final VoidCallback? onRemove;

  Future<void> _editPrice(BuildContext context) async {
    final result = await showDialog<_PriceEdit>(
      context: context,
      builder:
          (_) => _ConfirmPriceDialog(
            item: item,
            current: confirmedTotal,
            currentFood: foodChoice,
          ),
    );
    if (result == null) return;
    onConfirmPrice(result.total, result.isFood);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = SavvyWorld.shopping.accent;
    final price = item.estimatedTotalPrice;
    final need = shoppingNeedText(item);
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
                          need == null
                              ? shoppingProcurementText(item)
                              : '${shoppingProcurementText(item)} · $need',
                          key: Key('northstar-amount-${item.projectionKey}'),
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
                        if (onRemove != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: Key('northstar-remove-${item.projectionKey}'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.textSecondary,
                                minimumSize: const Size(48, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                tapTargetSize: MaterialTapTargetSize.padded,
                              ),
                              onPressed: enabled ? onRemove : null,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                              ),
                              label: const Text('Entfernen'),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 112),
                    child:
                        selected
                            ? _PriceConfirmButton(
                              projectionKey: item.projectionKey,
                              confirmedTotal: confirmedTotal,
                              enabled: enabled,
                              onPressed: () => _editPrice(context),
                            )
                            : Padding(
                              padding: const EdgeInsets.only(
                                top: 12,
                                right: 4,
                              ),
                              child: Text(
                                price == null
                                    ? 'Preis unbekannt'
                                    : 'ca. ${formatShoppingPrice(price)}',
                                textAlign: TextAlign.end,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight:
                                      price == null
                                          ? FontWeight.w500
                                          : FontWeight.w700,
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
      ),
    );
  }
}

/// The price control of a TICKED row: "Preis" until the user confirms what
/// they paid, then the confirmed amount with a check. The estimate is never
/// shown here as if it were paid.
class _PriceConfirmButton extends StatelessWidget {
  const _PriceConfirmButton({
    required this.projectionKey,
    required this.confirmedTotal,
    required this.enabled,
    required this.onPressed,
  });

  final String projectionKey;
  final double? confirmedTotal;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final accent = SavvyWorld.shopping.accent;
    final confirmed = confirmedTotal;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: TextButton.icon(
        key: Key('northstar-price-$projectionKey'),
        style: TextButton.styleFrom(
          foregroundColor: confirmed == null ? AppColors.textPrimary : accent,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: enabled ? onPressed : null,
        icon: Icon(
          confirmed == null ? Icons.euro_rounded : Icons.check_circle_rounded,
          size: 16,
        ),
        label: Text(
          confirmed == null ? 'Preis' : formatShoppingPrice(confirmed),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          semanticsLabel:
              confirmed == null
                  ? 'Bezahlten Preis eintragen'
                  : 'Bezahlt: ${formatShoppingPrice(confirmed)}. Ändern',
        ),
      ),
    );
  }
}

/// Result of the price dialog: `total == null` removes a confirmed price.
class _PriceEdit {
  const _PriceEdit(this.total, {this.isFood});
  final double? total;

  /// The explicit "Lebensmittel?" answer; `null` = not answered (unknown).
  final bool? isFood;
}

/// Asks what the user really paid for one row. Optional; the field starts
/// EMPTY (or with the price already confirmed) - the estimate is shown only
/// as a labelled hint and is never pre-filled as the paid amount.
class _ConfirmPriceDialog extends StatefulWidget {
  const _ConfirmPriceDialog({
    required this.item,
    required this.current,
    required this.currentFood,
  });

  final NorthstarProjectionItem item;
  final double? current;
  final bool? currentFood;

  @override
  State<_ConfirmPriceDialog> createState() => _ConfirmPriceDialogState();
}

class _ConfirmPriceDialogState extends State<_ConfirmPriceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text:
        widget.current == null
            ? ''
            : widget.current!.toStringAsFixed(2).replaceAll('.', ','),
  );
  String? _error;

  /// "Lebensmittel?" - no preselection; tapping the chosen answer again
  /// clears it back to unanswered.
  late bool? _food = widget.currentFood;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final total = parseShoppingPrice(_controller.text);
    if (total == null) {
      setState(() => _error = 'Bitte einen Betrag wie 3,49 eingeben.');
      return;
    }
    Navigator.of(context).pop(
      _PriceEdit(total, isFood: widget.item.isKnownFood ? null : _food),
    );
  }

  @override
  Widget build(BuildContext context) {
    final estimate = widget.item.estimatedTotalPrice;
    return AlertDialog(
      title: Text(widget.item.displayName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Was hast du für ${shoppingProcurementText(widget.item)} bezahlt?',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('northstar-price-field'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Bezahlt',
              suffixText: '€',
              errorText: _error,
              helperText:
                  estimate == null
                      ? null
                      : 'Schätzung: ${formatShoppingPrice(estimate)}',
            ),
          ),
          // Only when the backend does not already know the row is food.
          if (!widget.item.isKnownFood) ...[
            const SizedBox(height: 16),
            const Text('Lebensmittel?'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('northstar-food-yes'),
                  label: const Text('Ja'),
                  selected: _food == true,
                  onSelected:
                      (_) => setState(() => _food = _food == true ? null : true),
                ),
                ChoiceChip(
                  key: const Key('northstar-food-no'),
                  label: const Text('Nein'),
                  selected: _food == false,
                  onSelected:
                      (_) =>
                          setState(() => _food = _food == false ? null : false),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Gilt nur für diesen Einkauf. Nur Lebensmittel werden als '
              'Ausgabe in Finanzen gebucht.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (widget.current != null)
          TextButton(
            key: const Key('northstar-price-clear'),
            onPressed: () => Navigator.of(context).pop(const _PriceEdit(null)),
            child: const Text('Entfernen'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          key: const Key('northstar-price-save'),
          onPressed: _submit,
          child: const Text('Übernehmen'),
        ),
      ],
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
    required this.lastFinish,
  });

  final NorthstarShoppingProjection projection;
  final NorthstarShoppingState state;
  final Future<bool> Function() onFinish;

  /// Reads the backend's answer to the finish that was just accepted.
  final NorthstarFinishResult? Function() lastFinish;

  Future<void> _finish(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    // Captured while this footer is mounted: the snackbar outlives it (the
    // footer disappears with the last row).
    final navigator = Navigator.of(context);
    final container = ProviderScope.containerOf(context);
    final ok = await onFinish();
    if (!ok) return;
    // One-shot confirmation of the backend-accepted Finish. What it says about
    // Finance is exactly what the backend booked - never an estimate.
    HapticFeedback.lightImpact();
    final finished = lastFinish();
    final booked = finished?.foodExpenseAmount;
    final purchaseId = finished?.purchaseId;
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(
          booked == null
              ? 'Einkauf abgeschlossen.'
              : 'Einkauf abgeschlossen. ${formatShoppingPrice(booked)} in '
                  'Finanzen gebucht.',
        ),
        // The receipt of THIS trip belongs to THIS purchase: scanning it from
        // here carries the purchase along, so it enriches the purchase instead
        // of becoming a second one - no question asked.
        action:
            purchaseId == null
                ? null
                : SnackBarAction(
                  label: 'Bon scannen',
                  onPressed:
                      () => openReceiptCaptureOn(
                        navigator,
                        container,
                        initialPhoto: ImageSource.camera,
                        reconcileWithPurchaseId: purchaseId,
                      ),
                ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = SavvyWorld.shopping.accent;
    final total = projection.totalEstimatedCost;
    final selected = state.selectedItems.length;
    final confirmed = state.confirmedTotal;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(
          top: BorderSide(
            color:
                selected > 0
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
        // Bounded and scrollable (anchored to the bottom, so the finish button
        // stays reachable): with a large text size and the warnings the footer
        // must never push the list off a small screen.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.45,
          ),
          child: SingleChildScrollView(
            reverse: true,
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
            if (selected > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  confirmed == null
                      ? 'Preise sind optional. Ohne bestätigten Preis bleiben '
                          'deine Finanzen unverändert.'
                      : 'Bezahlt (bestätigt): ${formatShoppingPrice(confirmed)}',
                  key: const Key('northstar-confirmed-total'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color:
                        confirmed == null
                            ? AppColors.textMuted
                            : AppColors.textPrimary,
                    fontWeight:
                        confirmed == null ? FontWeight.w500 : FontWeight.w700,
                  ),
                ),
              ),
            if (state.unclassifiedPricedCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  state.unclassifiedPricedCount == 1
                      ? 'Für eine bepreiste Position fehlt „Lebensmittel? '
                          'Ja / Nein“. Dieser Betrag wird nicht als '
                          'Lebensmittelausgabe erfasst.'
                      : 'Für ${state.unclassifiedPricedCount} bepreiste '
                          'Positionen fehlt „Lebensmittel? Ja / Nein“. Diese '
                          'Beträge werden nicht als Lebensmittelausgaben '
                          'erfasst.',
                  key: const Key('northstar-unclassified-warning'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.warning,
                  ),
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
          ),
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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation.dart';
import '../../app/world_shell.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/adaptive.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_hero.dart';
import '../household/state/household_controller.dart';
import '../quick_add/quick_add_sheet.dart';
import 'kitchen_messages.dart';
import 'models/inventory_models.dart';
import 'models/inventory_value_summary.dart';
import 'state/inventory_controller.dart';
import 'widgets/expiry_radar_card.dart';
import 'widgets/inventory_grid_card.dart';
import 'widgets/inventory_tile.dart';
import 'widgets/item_edit_sheet.dart';
import 'widgets/kitchen_audit_sheet.dart';

/// Kitchen (SPEC-003 / SPEC-005, refreshed for SPEC-010).
///
/// SPEC-010 gives Kitchen the blue world identity: a transparent scaffold over
/// the shell's blue background wash, a Fridge Hero as the visual anchor, and an
/// adaptive inventory that turns into a responsive grid on wide screens while
/// keeping the full-width swipe-to-consume / swipe-to-discard rows on phones.
class KitchenScreen extends ConsumerWidget {
  const KitchenScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kitchen = ref.watch(inventoryControllerProvider);
    final household = ref.watch(householdSnapshotProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Küche')),
      floatingActionButton: const _QuickAddFab(),
      body: SafeArea(
        top: false,
        child: AsyncView<KitchenData>(
          value: kitchen,
          onRetry: () =>
              ref.read(inventoryControllerProvider.notifier).refresh(),
          builder: (context, data) => WorldRefresh(
            world: SavvyWorld.kitchen,
            onRefresh: () =>
                ref.read(inventoryControllerProvider.notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                  Spacing.pageGutter, Spacing.sm, Spacing.pageGutter, 96),
              children: [
                _FridgeHero(data: data),
                const SizedBox(height: Spacing.lg),
                const _KitchenAuditEntryCard(),
                const SizedBox(height: Spacing.lg),
                if (household.isShared) ...[
                  const _OwnerFilterBar(),
                  const SizedBox(height: Spacing.lg),
                ],
                if (data.radar.isNotEmpty) ...[
                  ExpiryRadarCard(
                    radar: data.radar,
                    onUseInTodaysRecipe: (entry) =>
                        _useInTodaysRecipe(context, ref, entry),
                  ),
                  const SizedBox(height: Spacing.xl),
                ],
                if (data.preparedMeals.isNotEmpty) ...[
                  Text('READY TO EAT · MEAL PREP',
                      style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: Spacing.md),
                  for (final item in data.preparedMeals) ...[
                    _tile(context, ref, household.currentUserId,
                        household.isShared, item,
                        pinned: true),
                    const SizedBox(height: Spacing.sm),
                  ],
                  const SizedBox(height: Spacing.md),
                ],
                if (data.isEmpty)
                  const _EmptyState(
                      message: 'Dein Vorrat ist leer. Zeit für den Einkauf!')
                else ...[
                  _InventorySection(
                    title: 'KÜHLSCHRANK (${data.fridgeItems.length})',
                    items: data.fridgeItems,
                    showOwnership: household.isShared,
                    currentUserId: household.currentUserId,
                    onConsume: (item) => _consume(context, ref, item),
                    onDiscard: (item) => _discard(context, ref, item),
                    onEdit: (item) => _edit(context, ref, item),
                    onDelete: (item) => _confirmDelete(context, ref, item),
                  ),
                  _InventorySection(
                    title: 'VORRAT & STAPLES (${data.pantryItems.length})',
                    items: data.pantryItems,
                    showOwnership: household.isShared,
                    currentUserId: household.currentUserId,
                    onConsume: (item) => _consume(context, ref, item),
                    onDiscard: (item) => _discard(context, ref, item),
                    onEdit: (item) => _edit(context, ref, item),
                    onDelete: (item) => _confirmDelete(context, ref, item),
                  ),
                  // SPEC-022A.3: an explicitly UNKNOWN storage location is
                  // never guessed into Kühlschrank/Vorrat from a
                  // compatibility placeholder — it gets its own honest
                  // section instead of being hidden or misclassified.
                  _InventorySection(
                    title: 'LAGERORT OFFEN (${data.openStorageItems.length})',
                    items: data.openStorageItems,
                    showOwnership: household.isShared,
                    currentUserId: household.currentUserId,
                    onConsume: (item) => _consume(context, ref, item),
                    onDiscard: (item) => _discard(context, ref, item),
                    onEdit: (item) => _edit(context, ref, item),
                    onDelete: (item) => _confirmDelete(context, ref, item),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    WidgetRef ref,
    int currentUserId,
    bool showOwnership,
    InventoryItem item, {
    bool pinned = false,
  }) {
    return InventoryTile(
      item: item,
      pinned: pinned,
      showOwnership: showOwnership,
      currentUserId: currentUserId,
      onConsume: (item) => _consume(context, ref, item),
      onDiscard: (item) => _discard(context, ref, item),
      onEdit: (item) => _edit(context, ref, item),
      onDelete: (item) => _confirmDelete(context, ref, item),
    );
  }

  /// Fast-action CTA on the radar: the recommendation engine already weighs
  /// expiring items, so we jump straight to the Today decision.
  void _useInTodaysRecipe(
      BuildContext context, WidgetRef ref, ExpiryRadarItem entry) {
    ref.read(selectedTabProvider.notifier).select(SavvyTab.dashboard);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).maybePop();
    messenger.showSnackBar(
      SnackBar(
        content:
            Text('„${entry.name}“ fließt in die heutige Empfehlung ein.'),
      ),
    );
  }

  /// SPEC-005 Goal 4 — open the edit sheet, PATCH the result.
  Future<void> _edit(
      BuildContext context, WidgetRef ref, InventoryItem item) async {
    final draft = await showItemEditSheet(context, item);
    if (draft == null || !context.mounted) return;
    try {
      await ref.read(inventoryControllerProvider.notifier).editItem(item, draft);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${draft.itemName} aktualisiert.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e);
    }
  }

  /// Long-press → delete. Explicitly framed as *not* waste, because the
  /// backend really does treat the two differently: `/discard` books a loss,
  /// `DELETE` does not.
  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, InventoryItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('„${item.itemName}“ löschen?'),
        content: const Text(
          'Der Artikel verschwindet ohne Buchung — kein Verbrauch, keine '
          'Verschwendung. Für tatsächlich Weggeworfenes nutze bitte das '
          'Wischen nach links.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(inventoryControllerProvider.notifier).deleteItem(item);
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e);
    }
  }

  Future<bool> _consume(
      BuildContext context, WidgetRef ref, InventoryItem item) async {
    try {
      final result =
          await ref.read(inventoryControllerProvider.notifier).consume(item);
      if (context.mounted) {
        final eventId = result.eventId;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              consumeMessage(item.itemName, obligation: result.obligation),
            ),
            // The natural place to fix a slip: right where it happened.
            duration: const Duration(seconds: 12),
            action: eventId == null
                ? null
                : SnackBarAction(
                    label: 'Rückgängig',
                    onPressed: () => _confirmReverse(context, ref, eventId),
                  ),
          ),
        );
      }
      return true;
    } catch (e) {
      if (!context.mounted) return false;
      _showError(context, e);
      return false;
    }
  }

  Future<void> _confirmReverse(
      BuildContext context, WidgetRef ref, int eventId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(reverseConsumptionConfirmTitle),
        content: const Text(reverseConsumptionConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Verbrauch rückgängig machen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final result = await ref
          .read(inventoryControllerProvider.notifier)
          .reverseConsumption(eventId);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(reversalMessage(result))));
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e);
    }
  }

  Future<bool> _discard(
      BuildContext context, WidgetRef ref, InventoryItem item) async {
    try {
      final result =
          await ref.read(inventoryControllerProvider.notifier).discard(item);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(discardMessage(item.itemName, result))),
        );
      }
      return true;
    } catch (e) {
      if (!context.mounted) return false;
      _showError(context, e);
      return false;
    }
  }

  void _showError(BuildContext context, Object e) {
    if (!context.mounted) return;
    final message = e is ApiException ? e.message : 'Aktion fehlgeschlagen.';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

/// SPEC-010 · Fridge Hero — the Kitchen world's visual anchor.
class _FridgeHero extends StatelessWidget {
  const _FridgeHero({required this.data});

  final KitchenData data;

  @override
  Widget build(BuildContext context) {
    // SPEC-022A.3: only confirmed prices contribute; an incomplete total
    // renders as "≥ X €" rather than implying it is exact (see
    // InventoryValueSummary).
    final summary = InventoryValueSummary.fromItems(data.items);
    final expiring = data.radar.length;
    final caption = data.isEmpty
        ? 'Vorrat leer — Zeit für den Einkauf.'
        : '${data.items.length} Artikel'
            '${expiring > 0 ? ' · $expiring bald fällig' : ' · alles frisch'}';
    final amount = summary.confirmedValue.toStringAsFixed(2);

    return WorldHero(
      world: SavvyWorld.kitchen,
      icon: Icons.kitchen_rounded,
      eyebrow: 'Kühlschrank',
      metric: summary.complete ? '$amount €' : '≥ $amount €',
      caption: caption,
    );
  }
}

/// Alle / Meine / Haushalt. Selecting a filter re-runs the inventory query
/// server-side (`?owner=`), it does not filter a local list.
class _OwnerFilterBar extends ConsumerWidget {
  const _OwnerFilterBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(ownerFilterProvider);
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<OwnerFilter>(
        segments: OwnerFilter.values
            .map((f) => ButtonSegment<OwnerFilter>(
                  value: f,
                  label: Text(f.label, textAlign: TextAlign.center),
                ))
            .toList(),
        selected: {selected},
        showSelectedIcon: false,
        onSelectionChanged: (s) =>
            ref.read(ownerFilterProvider.notifier).select(s.first),
      ),
    );
  }
}

/// One categorized inventory section (Fridge / Pantry).
///
/// Responsive by SPEC-010: single-column phones keep the full-width
/// [InventoryTile] with its swipe actions; wider layouts render a responsive
/// grid of [InventoryGridCard]s (icon, title, quantity, expiry badge).
class _InventorySection extends StatelessWidget {
  const _InventorySection({
    required this.title,
    required this.items,
    required this.showOwnership,
    required this.currentUserId,
    required this.onConsume,
    required this.onDiscard,
    required this.onEdit,
    required this.onDelete,
  });

  final String title;
  final List<InventoryItem> items;
  final bool showOwnership;
  final int currentUserId;
  final Future<bool> Function(InventoryItem item) onConsume;
  final Future<bool> Function(InventoryItem item) onDiscard;
  final void Function(InventoryItem item) onEdit;
  final void Function(InventoryItem item) onDelete;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: Spacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = Breakpoints.itemColumns(constraints.maxWidth);
            if (columns <= 1) {
              return Column(
                children: [
                  for (final item in items) ...[
                    InventoryTile(
                      item: item,
                      showOwnership: showOwnership,
                      currentUserId: currentUserId,
                      onConsume: onConsume,
                      onDiscard: onDiscard,
                      onEdit: onEdit,
                      onDelete: onDelete,
                    ),
                    const SizedBox(height: Spacing.sm),
                  ],
                ],
              );
            }
            return AdaptiveItemGrid(
              columns: columns,
              children: [
                for (final item in items)
                  InventoryGridCard(
                    item: item,
                    showOwnership: showOwnership,
                    currentUserId: currentUserId,
                    onConsume: onConsume,
                    onDiscard: onDiscard,
                    onEdit: onEdit,
                    onDelete: onDelete,
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: Spacing.md),
      ],
    );
  }
}

/// SPEC-003.1, Module B — prominent gradient Quick-Add FAB
/// (\"+ Manually Add Item\") for frictionless alpha test-data entry.
class _QuickAddFab extends StatelessWidget {
  const _QuickAddFab();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: AppColors.accentGradient,
        borderRadius: Corners.cardRadius,
        boxShadow: Elevations.soft(AppColors.primaryAccent),
      ),
      child: FloatingActionButton.extended(
        heroTag: 'quick-add-kitchen',
        onPressed: () => showQuickAddSheet(
          context,
          initialTarget: QuickAddTarget.inventory,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const Text(
          'Artikel hinzufügen',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// SPEC-021A — Kitchen Audit entry point: an honest description of what
/// happens on tap (structured, read-only inventory-candidate extraction
/// from free text), replacing the former "AI Recipe Generator" framing,
/// which promised recipe generation the backend never performed.
class _KitchenAuditEntryCard extends StatelessWidget {
  const _KitchenAuditEntryCard();

  static const String _valueProp =
      'Beschreibe, was du im Haus hast – POLAWARE erkennt daraus Vorschläge '
      'für deinen Bestand.';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: _valueProp,
      triggerMode: TooltipTriggerMode.longPress,
      child: Material(
        color: Colors.transparent,
        borderRadius: Corners.cardRadius,
        child: InkWell(
          onTap: () => showKitchenAuditSheet(context),
          borderRadius: Corners.cardRadius,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: Corners.cardRadius,
              border: Border.all(
                  color: AppColors.secondaryAccent.withValues(alpha: 0.45)),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppColors.secondaryAccent.withValues(alpha: 0.18),
                  AppColors.surface,
                ],
              ),
            ),
            // POL-57 pre-beta pass: the long value-prop description moved
            // to the long-press Tooltip above (still reachable, just no
            // longer forced onto the card) — a vertically compact single
            // row communicates the action just as clearly.
            padding: const EdgeInsets.symmetric(
              horizontal: Spacing.lg,
              vertical: Spacing.sm,
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: AppColors.accentGradient,
                    borderRadius: BorderRadius.circular(Corners.sm),
                    boxShadow: [
                      BoxShadow(
                        color:
                            AppColors.secondaryAccent.withValues(alpha: 0.4),
                        blurRadius: 14,
                      ),
                    ],
                  ),
                  child: const Icon(Icons.auto_awesome_rounded,
                      color: Colors.white, size: 18),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Text('Bestand mit KI erfassen',
                      style: theme.textTheme.titleMedium),
                ),
                const SizedBox(width: Spacing.sm),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xxl),
        child: Center(
          child: Text(
            message,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: AppColors.textMuted),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}


import '../../core/design/product_glyph.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_shell.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/adaptive.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_hero.dart';
import '../household/models/household_models.dart';
import '../household/state/household_controller.dart';
import '../meals/widgets/weekly_planner_sheet.dart';
import '../purchases/widgets/purchase_capture_screen.dart';
import '../quick_add/quick_add_sheet.dart';
import '../recipes/recipes_screen.dart';
import 'models/shopping_models.dart';
import 'reserve_profiles_screen.dart';
import 'shopping_messages.dart';
import 'state/shopping_controller.dart';
import 'widgets/shopping_grid_card.dart';
import 'widgets/shopping_item_edit_sheet.dart';

/// Shopping (SPEC-003 / SPEC-005 / SPEC-006, refreshed for SPEC-010).
///
/// SPEC-010 gives Shopping the yellow world identity: a transparent scaffold
/// over the shell's yellow background wash, a Shopping Focus Hero as the anchor,
/// and adaptive lists that become responsive grids on wide screens while
/// keeping the phone checkbox rows (with their swipe-to-remove gesture and a
/// subtle check confirmation) intact.
class ShoppingScreen extends ConsumerWidget {
  const ShoppingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shopping = ref.watch(shoppingControllerProvider);
    final household = ref.watch(householdSnapshotProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Einkauf'),
        actions: [
          IconButton(
            tooltip: 'Rezepte',
            icon: const Icon(Icons.menu_book_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RecipesScreen()),
            ),
          ),
          // SPEC-017C: the AppBar was already at its practical icon limit
          // with Rezepte + Barcode + Kassenbon — capture/Mindestbestände
          // share one overflow menu instead of adding a 4th independent
          // icon. Recipes stays the one primary, always-visible action.
          // SPEC-024: the previous separate "Barcode scannen" (SPEC-018A,
          // -> the legacy `/shopping/{ws}/barcode-purchase` endpoint) and
          // "Kassenbon scannen" (SPEC-003 static placeholder) menu items
          // are replaced by ONE "Einkauf erfassen" entry point — the
          // unified Capture Purchase flow, whose barcode input method now
          // goes through the canonical `/purchases/{workspace_id}` command
          // instead of the legacy endpoint. See
          // `widgets/barcode_purchase_sheet.dart`'s module docstring for
          // why that legacy sheet/endpoint is deliberately left in place,
          // unreferenced, rather than deleted.
          PopupMenuButton<String>(
            tooltip: 'Weitere Aktionen',
            onSelected: (value) {
              switch (value) {
                case 'capture':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PurchaseCaptureScreen()),
                  );
                case 'reserve':
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ReserveProfilesScreen()),
                  );
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'capture', child: Text('Einkauf erfassen')),
              PopupMenuItem(value: 'reserve', child: Text('Mindestbestände')),
            ],
          ),
          const SizedBox(width: Spacing.xs),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: const _ShoppingQuickAddFab(),
      body: SafeArea(
        top: false,
        child: AsyncView<ShoppingData>(
          value: shopping,
          onRetry: () =>
              ref.read(shoppingControllerProvider.notifier).refresh(),
          builder: (context, data) => Column(
            children: [
              Expanded(
                child: WorldRefresh(
                  world: SavvyWorld.shopping,
                  onRefresh: () =>
                      ref.read(shoppingControllerProvider.notifier).refresh(),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                        Spacing.pageGutter, Spacing.sm, Spacing.pageGutter, 104),
                    children: [
                      _ShoppingHero(data: data),
                      const SizedBox(height: Spacing.lg),
                      _PlanSummaryCard(
                        data: data,
                        onApplyPlan: () => _applyPlan(context, ref),
                      ),
                      const SizedBox(height: Spacing.xl),
                      _ListSection(
                        title:
                            'DIESE WOCHE BENÖTIGT (${data.neededThisWeek.length})',
                        accent: AppColors.primaryAccent,
                        items: data.neededThisWeek,
                        household: household,
                        // POL-57 P2B: honest, backend-derived distinction —
                        // `plan.plannedMeals` (from the same 7-day plan the
                        // Weekly Planner populates) tells us whether this is
                        // "nothing missing" or "no plan exists yet"; never
                        // guessed from the empty list alone.
                        emptyMessage: data.plan.plannedMeals == 0
                            ? 'Noch kein Essensplan für diese Woche — der '
                                'Wochenplaner sagt dir, was du brauchst.'
                            : 'Alles für den 7-Tage-Plan ist bereits im Haus.',
                        emptyActionLabel: data.plan.plannedMeals == 0
                            ? 'Wochenplaner öffnen'
                            : null,
                        onEmptyAction: data.plan.plannedMeals == 0
                            ? () => showWeeklyPlannerSheet(context)
                            : null,
                        onToggle: (item, checked) =>
                            _toggle(context, ref, item, checked),
                        onPurchase: (item) => _purchase(context, ref, item),
                        onEdit: (item) => _edit(context, ref, item),
                        onDelete: (item) => _delete(context, ref, item),
                      ),
                      const SizedBox(height: Spacing.lg),
                      _ListSection(
                        title:
                            'VORRAT & LANGFRISTIG (${data.futureStock.length})',
                        accent: AppColors.secondaryAccent,
                        items: data.futureStock,
                        household: household,
                        emptyMessage: 'Noch keine Mindestbestände '
                            'festgelegt — leg fest, was nie ausgehen soll.',
                        emptyActionLabel: 'Mindestbestand festlegen',
                        onEmptyAction: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const ReserveProfilesScreen()),
                        ),
                        onToggle: (item, checked) =>
                            _toggle(context, ref, item, checked),
                        onPurchase: (item) => _purchase(context, ref, item),
                        onEdit: (item) => _edit(context, ref, item),
                        onDelete: (item) => _delete(context, ref, item),
                      ),
                    ],
                  ),
                ),
              ),
              _TotalHaulFooter(data: data),
            ],
          ),
        ),
      ),
    );
  }

  /// Abhaken ist reversibel und bucht nichts — das war vorher nicht möglich.
  Future<void> _toggle(BuildContext context, WidgetRef ref,
      ShoppingItem item, bool checked) async {
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .toggleChecked(item, checked);
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e, 'Konnte nicht gespeichert werden.');
    }
  }

  /// Checkout: Asset-Transfer in den Kühlschrank.
  Future<void> _purchase(
      BuildContext context, WidgetRef ref, ShoppingItem item) async {
    try {
      final result =
          await ref.read(shoppingControllerProvider.notifier).purchase(item);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(purchaseMessage(item.itemName, result.assetCost)),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e, 'Checkout fehlgeschlagen.');
    }
  }

  /// SPEC-006: turns the shown plan into concrete list rows.
  Future<void> _applyPlan(BuildContext context, WidgetRef ref) async {
    try {
      final result = await ref
          .read(shoppingControllerProvider.notifier)
          .applyPlanToList();
      if (!context.mounted) return;
      final msg = result.createdCount == 0
          ? 'Alles aus dem Plan steht bereits auf der Liste.'
          : '${result.createdCount} Artikel aus dem Plan übernommen'
              '${result.skippedCount > 0 ? ' · ${result.skippedCount} bereits vorhanden' : ''}'
              ' · ≈ ${result.totalCost.toStringAsFixed(2)} €.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e, 'Plan konnte nicht übernommen werden.');
    }
  }

  Future<void> _edit(
      BuildContext context, WidgetRef ref, ShoppingItem item) async {
    final draft = await showShoppingItemEditSheet(context, item);
    if (draft == null || !context.mounted) return;
    try {
      await ref.read(shoppingControllerProvider.notifier).editItem(item, draft);
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e, 'Konnte nicht gespeichert werden.');
    }
  }

  Future<void> _delete(
      BuildContext context, WidgetRef ref, ShoppingItem item) async {
    try {
      await ref.read(shoppingControllerProvider.notifier).deleteItem(item);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${item.itemName} von der Liste entfernt.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, e, 'Löschen fehlgeschlagen.');
    }
  }

  void _showError(BuildContext context, Object e, String fallback) {
    if (!context.mounted) return;
    final message = e is ApiException ? e.message : fallback;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

/// SPEC-010 · Shopping Focus Hero — the Shopping world's visual anchor.
class _ShoppingHero extends StatelessWidget {
  const _ShoppingHero({required this.data});

  final ShoppingData data;

  @override
  Widget build(BuildContext context) {
    final caption = data.openCount == 0
        ? 'Liste erledigt — alles im Haus.'
        : '${data.openCount} offen'
            '${data.todayCount > 0 ? ' · ${data.todayCount} heute nötig' : ''}';

    return WorldHero(
      world: SavvyWorld.shopping,
      icon: Icons.shopping_cart_rounded,
      eyebrow: 'Einkaufsfokus',
      metric: '≈ ${data.totalEstimate.toStringAsFixed(2)} €',
      caption: caption,
    );
  }
}

/// Header summary — the generated 7-day plan vs. budget, plus (SPEC-006) the
/// plan's own suggestions and a one-tap \"turn plan into list\" action.
class _PlanSummaryCard extends StatelessWidget {
  const _PlanSummaryCard({required this.data, required this.onApplyPlan});

  final ShoppingData data;
  final VoidCallback onApplyPlan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = data.plan;
    final suggestions = plan.items;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Plan (${plan.days} Tage)',
                    style: theme.textTheme.titleMedium),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: (plan.fitsBudget
                            ? AppColors.success
                            : AppColors.warning)
                        .withValues(alpha: 0.15),
                    borderRadius: Corners.pillRadius,
                  ),
                  child: Text(
                    plan.fitsBudget ? 'im Budget' : 'über Budget',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: plan.fitsBudget
                          ? AppColors.success
                          : AppColors.warning,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            Row(
              children: [
                Expanded(
                  child: _SummaryStat(
                    label: 'Offen',
                    value: '${data.openCount}',
                  ),
                ),
                Expanded(
                  child: _SummaryStat(
                    label: 'Offen geschätzt',
                    value: '≈ ${data.openEstimate.toStringAsFixed(2)} €',
                  ),
                ),
                Expanded(
                  child: _SummaryStat(
                    label: 'Mahlzeiten',
                    value: '${plan.makeableMeals}/${plan.plannedMeals}',
                  ),
                ),
              ],
            ),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: Spacing.lg),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: Spacing.md),
              Text('VORSCHLÄGE AUS DEM PLAN (${suggestions.length})',
                  style: theme.textTheme.labelMedium),
              const SizedBox(height: Spacing.md),
              for (final s in suggestions.take(4)) ...[
                _PlanSuggestionRow(entry: s),
                const SizedBox(height: 6),
              ],
              if (suggestions.length > 4)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 4),
                  child: Text('+${suggestions.length - 4} weitere',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted)),
                ),
              const SizedBox(height: Spacing.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: onApplyPlan,
                  icon: const Icon(Icons.playlist_add_rounded, size: 18),
                  label: Text(
                    'Aus Plan übernehmen · ≈ ${plan.totalCost.toStringAsFixed(2)} €',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One suggestion line inside the plan card: icon · name · menge · preis, with
/// a leading urgency dot (rot = heute nötig, grau = später).
class _PlanSuggestionRow extends StatelessWidget {
  const _PlanSuggestionRow({required this.entry});

  final ShoppingPlanEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isToday = entry.priority.isToday;
    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: isToday ? AppColors.error : AppColors.textMuted,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          resolveProductGlyph(
              name: entry.name, backendIcon: entry.icon, category: entry.cat),
          style: const TextStyle(fontSize: 15),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            entry.name,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        Text(
          '${_quantityLabel(entry)} · ${entry.est.toStringAsFixed(2)} €',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  /// SPEC-013: "750 g → 1000 g" when procurement rounding changes the raw
  /// requirement, else just the plain amount — plan preview shows both
  /// numbers only when they actually differ.
  static String _quantityLabel(ShoppingPlanEntry entry) {
    final base = '${_trim(entry.amount)} ${entry.unit}';
    if ((entry.requiredAmount - entry.amount).abs() < 0.005) return base;
    return '${_trim(entry.requiredAmount)} ${entry.unit} → $base';
  }
}

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

/// One Smart-List section with its accent-colored header.
///
/// Responsive by SPEC-010: single-column phones keep the full-width checkbox
/// [_ShoppingRow] with swipe-to-remove; wider layouts render a responsive grid
/// of [ShoppingGridCard]s.
class _ListSection extends StatelessWidget {
  const _ListSection({
    required this.title,
    required this.accent,
    required this.items,
    required this.household,
    required this.emptyMessage,
    this.emptyActionLabel,
    this.onEmptyAction,
    required this.onToggle,
    required this.onPurchase,
    required this.onEdit,
    required this.onDelete,
  });

  final String title;
  final Color accent;
  final List<ShoppingItem> items;
  final Household household;
  final String emptyMessage;

  /// POL-57 P2B: when non-null (together with [onEmptyAction]), the empty
  /// state offers one concrete next step instead of just stating that
  /// nothing is here — mirrors the same "empty state with a real CTA"
  /// pattern P0D already established for Reserve Profiles.
  final String? emptyActionLabel;
  final VoidCallback? onEmptyAction;
  final void Function(ShoppingItem item, bool checked) onToggle;
  final ValueChanged<ShoppingItem> onPurchase;
  final ValueChanged<ShoppingItem> onEdit;
  final ValueChanged<ShoppingItem> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(title, style: theme.textTheme.labelMedium),
          ],
        ),
        const SizedBox(height: Spacing.md),
        if (items.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    emptyMessage,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                  if (emptyActionLabel != null && onEmptyAction != null) ...[
                    const SizedBox(height: Spacing.sm),
                    OutlinedButton(
                      onPressed: onEmptyAction,
                      child: Text(emptyActionLabel!),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = Breakpoints.itemColumns(constraints.maxWidth);
              if (columns <= 1) {
                return Column(
                  children: [
                    for (final item in items) ...[
                      RepaintBoundary(
                        key: ValueKey('shopping-row-boundary-${item.id}'),
                        child: _ShoppingRow(
                          item: item,
                          household: household,
                          onToggle: (checked) => onToggle(item, checked),
                          onPurchase: () => onPurchase(item),
                          onEdit: () => onEdit(item),
                          onDelete: () => onDelete(item),
                        ),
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
                    RepaintBoundary(
                      key: ValueKey('shopping-grid-boundary-${item.id}'),
                      child: ShoppingGridCard(
                        item: item,
                        household: household,
                        onToggle: (checked) => onToggle(item, checked),
                        onPurchase: () => onPurchase(item),
                        onEdit: () => onEdit(item),
                        onDelete: () => onDelete(item),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ShoppingRow extends StatelessWidget {
  const _ShoppingRow({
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
    return Dismissible(
      key: ValueKey('shopping-${item.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        onDelete();
        // The controller removes the row optimistically and rolls back on
        // failure, so the Dismissible must not also remove it.
        return false;
      },
      background: const SizedBox.shrink(),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: AppColors.error.withValues(alpha: 0.14),
          borderRadius: Corners.cardRadius,
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Entfernen',
                style: TextStyle(
                    color: AppColors.error, fontWeight: FontWeight.w700)),
            SizedBox(width: 8),
            Icon(Icons.delete_outline_rounded,
                color: AppColors.error, size: 22),
          ],
        ),
      ),
      // Native Checkbox feedback is already animated (SPEC-010 kept a
      // lightweight, single response per tap) — no extra whole-card scale
      // effect on top of it, so checking/unchecking stays cheap even with
      // many rows on screen.
      child: Card(
        child: Column(
          children: [
            CheckboxListTile(
              value: item.checked,
              onChanged: (checked) => onToggle(checked ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: AppColors.primaryAccent,
              shape: RoundedRectangleBorder(borderRadius: Corners.cardRadius),
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      item.itemName,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        decoration:
                            item.checked ? TextDecoration.lineThrough : null,
                        color: item.checked
                            ? AppColors.textMuted
                            : AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (!item.checked) ...[
                    const SizedBox(width: 8),
                    _SourceBadge(item: item),
                  ],
                  if (item.isNeededToday && !item.checked) ...[
                    const SizedBox(width: 8),
                    const _TodayBadge(),
                  ],
                  if (household.isShared) ...[
                    const SizedBox(width: 8),
                    _OwnerChip(
                      ownership: item.ownership,
                      currentUserId: household.currentUserId,
                    ),
                  ],
                ],
              ),
              subtitle: Text(
                '${_quantityLabel(item)} · ${item.category}',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
              secondary: Text(
                '${item.estPrice.toStringAsFixed(2)} €',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Bearbeiten'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onPurchase,
                      icon: const Icon(Icons.shopping_basket_rounded,
                          size: 18),
                      label: const Text('Gekauft'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  /// SPEC-013: mirrors `ShoppingGridCard`'s package-aware quantity label.
  static String _quantityLabel(ShoppingItem item) {
    final base = '${_trim(item.amount)} ${item.unit}';
    if (!item.hasKnownPackage) return base;
    return '$base (${item.packagesToBuy} × ${_trim(item.packageSize!)} ${item.packageUnit})';
  }
}

class _OwnerChip extends StatelessWidget {
  const _OwnerChip({required this.ownership, required this.currentUserId});

  final ItemOwnership ownership;
  final int currentUserId;

  @override
  Widget build(BuildContext context) {
    final color = ownership.isHouseholdOwned
        ? AppColors.textMuted
        : ownership.isMine(currentUserId)
            ? AppColors.primaryAccent
            : AppColors.warning;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: Corners.pillRadius,
      ),
      child: Text(
        ownership.label(currentUserId).toUpperCase(),
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    );
  }
}

/// POL-57 P2B: "why is this on my list?" — mirrors
/// `ShoppingGridCard`'s own badge exactly (see `ShoppingItem.source`'s doc
/// comment for how the classification is derived); each widget keeps its
/// own tiny label/color mapping, matching how `_quantityLabel` is already
/// duplicated per-widget in this file rather than shared.
class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.item});

  final ShoppingItem item;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (item.source) {
      ShoppingItemSource.plannedMeal => ('PLAN', AppColors.info),
      ShoppingItemSource.reserve => ('VORRAT', AppColors.warning),
      ShoppingItemSource.manual => ('MANUELL', AppColors.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: Corners.pillRadius,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    );
  }
}

/// SPEC-006 urgency marker: \"HEUTE\" for items the backend flagged as needed
/// today (missing ingredient of a today meal, or a fully-out staple).
class _TodayBadge extends StatelessWidget {
  const _TodayBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.16),
        borderRadius: Corners.pillRadius,
      ),
      child: const Text(
        'HEUTE',
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: AppColors.error,
        ),
      ),
    );
  }
}

/// Sticky footer — the dynamically estimated total haul price.
class _TotalHaulFooter extends StatelessWidget {
  const _TotalHaulFooter({required this.data});

  final ShoppingData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('GESCHÄTZTER HAUL', style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                Text(
                  '${data.items.length} Artikel · ${data.openCount} offen'
                  '${data.todayCount > 0 ? ' · ${data.todayCount} heute' : ''}',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          ShaderMask(
            shaderCallback: (bounds) =>
                AppColors.accentGradient.createShader(bounds),
            child: Text(
              '≈ ${data.totalEstimate.toStringAsFixed(2)} €',
              style: theme.textTheme.headlineMedium
                  ?.copyWith(color: Colors.white, fontSize: 26),
            ),
          ),
        ],
      ),
    );
  }
}

/// SPEC-003.1, Module B — Quick-Add FAB, lifted above the sticky
/// total-haul footer and pre-targeting the shopping list.
class _ShoppingQuickAddFab extends StatelessWidget {
  const _ShoppingQuickAddFab();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 76),
      child: Container(
        decoration: BoxDecoration(
          gradient: AppColors.accentGradient,
          borderRadius: Corners.cardRadius,
          boxShadow: Elevations.soft(AppColors.primaryAccent),
        ),
        child: FloatingActionButton.extended(
          heroTag: 'quick-add-shopping',
          onPressed: () => showQuickAddSheet(
            context,
            initialTarget: QuickAddTarget.shoppingList,
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          icon: const Icon(Icons.add_rounded, color: Colors.white),
          label: const Text(
            'Artikel hinzufügen',
            style:
                TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../../household/state/household_controller.dart';
import '../models/shopping_models.dart';
import '../state/shopping_controller.dart';

/// SPEC-005 Goal 3 — the edit sheet for a shopping-list entry.
///
/// Returns the edited [ShoppingItemDraft], or `null` when the user backs out.
/// Persisting is the controller's job; this widget is a pure form.
Future<ShoppingItemDraft?> showShoppingItemEditSheet(
  BuildContext context,
  ShoppingItem item,
) {
  return showModalBottomSheet<ShoppingItemDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: _ShoppingItemEditSheet(item: item),
    ),
  );
}

class _ShoppingItemEditSheet extends ConsumerStatefulWidget {
  const _ShoppingItemEditSheet({required this.item});

  final ShoppingItem item;

  @override
  ConsumerState<_ShoppingItemEditSheet> createState() =>
      _ShoppingItemEditSheetState();
}

class _ShoppingItemEditSheetState
    extends ConsumerState<_ShoppingItemEditSheet> {
  late ShoppingItemDraft _draft = ShoppingItemDraft.fromItem(widget.item);
  late final TextEditingController _name =
      TextEditingController(text: _draft.itemName);
  late final TextEditingController _amount =
      TextEditingController(text: _trim(_draft.amount));
  late final TextEditingController _unit =
      TextEditingController(text: _draft.unit);
  late final TextEditingController _price =
      TextEditingController(text: _draft.pricePerUnit.toStringAsFixed(2));

  // SPEC-013: the package-confirmation form is prefilled with the currently
  // known package (if any) so re-confirming/updating it is just editing
  // these two fields and tapping "Bestätigen" again.
  late final TextEditingController _packageSize = TextEditingController(
    text: widget.item.packageSize == null
        ? ''
        : _trim(widget.item.packageSize!),
  );
  late final TextEditingController _packageUnit =
      TextEditingController(text: widget.item.packageUnit ?? widget.item.unit);
  bool _confirmingPackage = false;

  // SPEC-017B: prefilled with the currently configured minimum-stock target
  // (empty when none exists) — editing/saving is a distinct action from
  // both "Menge" (a one-off purchase correction) and the package section
  // (a package-size fact), same separation of concerns as those two.
  late final TextEditingController _reserveAmount = TextEditingController(
    text: widget.item.reserveTarget == null ? '' : _trim(widget.item.reserveTarget!),
  );
  bool _savingReserve = false;
  bool _removingReserve = false;

  String? _error;

  @override
  void initState() {
    super.initState();
    // The live total preview mirrors the backend formula
    // (est_price = amount * price_per_unit) so what the user sees here is
    // exactly what will be stored.
    _amount.addListener(_recalculate);
    _price.addListener(_recalculate);
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _unit.dispose();
    _price.dispose();
    _packageSize.dispose();
    _packageUnit.dispose();
    _reserveAmount.dispose();
    super.dispose();
  }

  void _recalculate() {
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    final price = double.tryParse(_price.text.replaceAll(',', '.'));
    if (amount == null || price == null) return;
    setState(() => _draft =
        _draft.copyWith(amount: amount, pricePerUnit: price));
  }

  Future<void> _resetProcurement() async {
    try {
      // The controller replaces this row's state directly (same pattern as
      // a normal edit) — popping with `null` tells the caller there is no
      // separate PATCH to send.
      await ref
          .read(shoppingControllerProvider.notifier)
          .resetProcurement(widget.item);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Konnte nicht zurückgesetzt werden.');
    }
  }

  Future<void> _confirmPackage() async {
    final size = double.tryParse(_packageSize.text.replaceAll(',', '.'));
    final unit = _packageUnit.text.trim();
    if (size == null || size <= 0) {
      setState(() => _error = 'Packungsgröße muss größer als 0 sein.');
      return;
    }
    if (unit.isEmpty) {
      setState(() => _error = 'Einheit darf nicht leer sein.');
      return;
    }

    setState(() {
      _confirmingPackage = true;
      _error = null;
    });
    try {
      // Confirming reusable package knowledge is a DISTINCT action from
      // editing "Menge" below — it teaches Savvy the package size for
      // every future automatic row of this product, and only updates
      // THIS row's own buy quantity when it is currently in automatic
      // mode (see backend `confirm_item_package_profile`). The controller
      // replaces this row's state directly, so closing the sheet here
      // shows the recomputed "2 × 500 g / Kaufen: 1000 g" immediately.
      await ref.read(shoppingControllerProvider.notifier).confirmPackageProfile(
            widget.item,
            packageSize: size,
            packageUnit: unit,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Packungsgröße konnte nicht bestätigt werden — passt die '
            'Einheit zur benötigten Menge?';
      });
    } finally {
      if (mounted) setState(() => _confirmingPackage = false);
    }
  }

  Future<void> _saveReserve() async {
    final amount = double.tryParse(_reserveAmount.text.replaceAll(',', '.'));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Mindestbestand muss größer als 0 sein.');
      return;
    }
    setState(() {
      _savingReserve = true;
      _error = null;
    });
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .setReserveProfile(widget.item, amount);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Mindestbestand konnte nicht gespeichert werden.');
    } finally {
      if (mounted) setState(() => _savingReserve = false);
    }
  }

  Future<void> _removeReserve() async {
    setState(() {
      _removingReserve = true;
      _error = null;
    });
    try {
      await ref
          .read(shoppingControllerProvider.notifier)
          .removeReserveProfile(widget.item);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Mindestbestand konnte nicht entfernt werden.');
    } finally {
      if (mounted) setState(() => _removingReserve = false);
    }
  }

  void _submit() {
    final name = _name.text.trim();
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    final price = double.tryParse(_price.text.replaceAll(',', '.'));

    if (name.isEmpty) {
      setState(() => _error = 'Name darf nicht leer sein.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Menge muss größer als 0 sein.');
      return;
    }
    if (price == null || price < 0) {
      setState(() => _error = 'Preis darf nicht negativ sein.');
      return;
    }

    Navigator.of(context).pop(_draft.copyWith(
      itemName: name,
      amount: amount,
      pricePerUnit: price,
      unit: _unit.text.trim().isEmpty ? 'Stk' : _unit.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final household = ref.watch(householdSnapshotProvider);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('Eintrag bearbeiten', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Artikel'),
            ),
            const SizedBox(height: 12),
            _PackageProfileSection(
              item: widget.item,
              packageSizeController: _packageSize,
              packageUnitController: _packageUnit,
              confirming: _confirmingPackage,
              onConfirm: _confirmPackage,
              onReset: widget.item.procurementMode == ProcurementMode.override_
                  ? _resetProcurement
                  : null,
            ),
            const SizedBox(height: 12),
            _ReserveProfileSection(
              item: widget.item,
              amountController: _reserveAmount,
              saving: _savingReserve,
              removing: _removingReserve,
              onSave: _saveReserve,
              onRemove: widget.item.reserveProfileId == null ? null : _removeReserve,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _amount,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: const InputDecoration(labelText: 'Menge'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _unit,
                    decoration: const InputDecoration(labelText: 'Einheit'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Preis pro Einheit (€)',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Geschätzt gesamt',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textMuted)),
                const Spacer(),
                Text(
                  '≈ ${_draft.estimatedTotal.toStringAsFixed(2)} €',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            if (household.isShared) ...[
              const SizedBox(height: 16),
              Text('FÜR', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Haushalt'),
                    selected: _draft.ownership.isHouseholdOwned,
                    onSelected: (_) => setState(() => _draft = _draft.copyWith(
                          ownership: _draft.ownership.copyWith(
                            clearOwner: true,
                            visibility: ItemVisibility.household,
                          ),
                        )),
                  ),
                  for (final member in household.ownerCandidates)
                    ChoiceChip(
                      label: Text(member.isMe ? 'Ich' : member.name),
                      selected: _draft.ownership.ownerId == member.userId,
                      onSelected: (_) =>
                          setState(() => _draft = _draft.copyWith(
                                ownership: _draft.ownership.copyWith(
                                  ownerId: member.userId,
                                  ownerName: member.name,
                                ),
                              )),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Die Zuordnung bleibt beim Einräumen in den Kühlschrank '
                'erhalten.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Abbrechen'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _submit,
                    child: const Text('Speichern'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}

/// SPEC-013: the reachable package-confirmation section, shown for every
/// item — "Benötigt: 750 g" + either "2 × 500 g / Kaufen: 1000 g" (known
/// package) or "Packungsgröße unbekannt" (unknown), plus an inline
/// size/unit form to enter/confirm/update the package. Editing "Menge"
/// above this section (in the parent sheet) is a SEPARATE, one-off
/// purchase-quantity correction — confirming here instead teaches Savvy a
/// REUSABLE package size for every future automatic row of this product
/// (see `ShoppingController.confirmPackageProfile`'s doc).
class _PackageProfileSection extends StatelessWidget {
  const _PackageProfileSection({
    required this.item,
    required this.packageSizeController,
    required this.packageUnitController,
    required this.confirming,
    required this.onConfirm,
    this.onReset,
  });

  final ShoppingItem item;
  final TextEditingController packageSizeController;
  final TextEditingController packageUnitController;
  final bool confirming;
  final VoidCallback onConfirm;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final required = _ShoppingItemEditSheetState._trim(item.requiredAmount);
    final packageLine = item.hasKnownPackage
        ? '${item.packagesToBuy} × ${_ShoppingItemEditSheetState._trim(item.packageSize!)} '
            '${item.packageUnit} · Kaufen: ${_ShoppingItemEditSheetState._trim(item.amount)} ${item.unit}'
        : 'Packungsgröße unbekannt';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Benötigt: $required ${item.unit}',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
          Text(
            packageLine,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
          // SPEC-017B: intentional minimum-stock contribution — kept
          // strictly separate from incidental package surplus below, both
          // in copy and in which quantity each line reports.
          if (item.hasReserveContribution)
            Text(
              'Davon ${_ShoppingItemEditSheetState._trim(item.reserveRequiredAmount)} '
              '${item.unit} für Mindestbestand',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          if (item.hasPackageSurplus)
            Text(
              'Davon bleiben ${_ShoppingItemEditSheetState._trim(item.packageSurplus)} '
              '${item.unit} übrig',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          if (item.procurementMode == ProcurementMode.override_)
            Text(
              'Menge manuell angepasst',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
                fontStyle: FontStyle.italic,
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: packageSizeController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Packungsgröße',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: packageUnitController,
                  decoration: const InputDecoration(
                    labelText: 'Einheit',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: confirming ? null : onConfirm,
                child: Text(item.hasKnownPackage ? 'Ändern' : 'Bestätigen'),
              ),
            ],
          ),
          if (onReset != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onReset,
                child: const Text('Menge automatisch neu berechnen'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// SPEC-017B: explicit, user-controlled minimum-stock section — separate
/// heading and copy family from `_PackageProfileSection` on purpose, so it
/// can never visually merge with package-surplus explanations. Empty/off
/// when no `ReserveProfile` exists yet; prefilled with the configured
/// target otherwise. "Speichern" always upserts (create or update); a
/// "Entfernen" action appears only once a profile actually exists.
class _ReserveProfileSection extends StatelessWidget {
  const _ReserveProfileSection({
    required this.item,
    required this.amountController,
    required this.saving,
    required this.removing,
    required this.onSave,
    this.onRemove,
  });

  final ShoppingItem item;
  final TextEditingController amountController;
  final bool saving;
  final bool removing;
  final VoidCallback onSave;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = saving || removing;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Mindestbestand', style: theme.textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(
            item.reserveTarget == null
                ? 'Savvy kauft standardmäßig nur, was für Pläne fehlt.'
                : 'Du möchtest ${_ShoppingItemEditSheetState._trim(item.reserveTarget!)} '
                    '${item.unit} zusätzlich zuhause haben.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Menge (${item.unit})',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: busy ? null : onSave,
                child: const Text('Speichern'),
              ),
            ],
          ),
          if (onRemove != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: busy ? null : onRemove,
                child: const Text('Mindestbestand entfernen'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

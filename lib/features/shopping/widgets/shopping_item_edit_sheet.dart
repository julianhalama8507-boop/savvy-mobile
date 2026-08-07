import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../../household/state/household_controller.dart';
import '../models/shopping_models.dart';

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
    super.dispose();
  }

  void _recalculate() {
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    final price = double.tryParse(_price.text.replaceAll(',', '.'));
    if (amount == null || price == null) return;
    setState(() => _draft =
        _draft.copyWith(amount: amount, pricePerUnit: price));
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

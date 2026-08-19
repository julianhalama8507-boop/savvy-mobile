import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../../household/state/household_controller.dart';
import '../models/inventory_models.dart';

/// SPEC-005 Goal 4 — the edit sheet for a fridge item.
///
/// Returns the edited [InventoryItemDraft], or `null` when the user backs
/// out. Persisting is the caller's job (the controller owns the mutation and
/// the cross-domain sync), so this widget stays a pure form.
Future<InventoryItemDraft?> showItemEditSheet(
  BuildContext context,
  InventoryItem item,
) {
  return showModalBottomSheet<InventoryItemDraft>(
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
      child: _ItemEditSheet(item: item),
    ),
  );
}

class _ItemEditSheet extends ConsumerStatefulWidget {
  const _ItemEditSheet({required this.item});

  final InventoryItem item;

  @override
  ConsumerState<_ItemEditSheet> createState() => _ItemEditSheetState();
}

class _ItemEditSheetState extends ConsumerState<_ItemEditSheet> {
  late InventoryItemDraft _draft = InventoryItemDraft.fromItem(widget.item);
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
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _unit.dispose();
    _price.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    final price = double.tryParse(_price.text.replaceAll(',', '.'));

    // Validated here as well as on the backend: the API is the authority,
    // but a round trip just to be told "amount must be positive" is a poor
    // experience and the rules are trivially stable.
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
      unit: _unit.text.trim().isEmpty ? 'Stk' : _unit.text.trim(),
      pricePerUnit: price,
    ));
  }

  Future<void> _pickDate() async {
    // A temporary UI-only default for the calendar's initial view when no
    // date is known yet — this is never itself persisted; only an actual
    // tap-to-select below writes into the draft (see the `picked != null`
    // guard). Never invents "today + N days" or any other heuristic.
    final picked = await showDatePicker(
      context: context,
      initialDate: _draft.expirationDate ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (picked != null) {
      setState(() => _draft = _draft.copyWith(expirationDate: picked));
    }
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
            Text('Artikel bearbeiten', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name'),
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
                helperText: 'Fließt in den Kühlschrank-Wert und das Budget ein',
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_rounded),
              title: const Text('Haltbar bis'),
              subtitle: Text(_formatDate(_draft.expirationDate)),
              trailing: TextButton(
                onPressed: _pickDate,
                child: const Text('Ändern'),
              ),
            ),
            const SizedBox(height: 4),
            Text('LAGERORT', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            SegmentedButton<StorageLocation>(
              segments: StorageLocation.values
                  .map((l) => ButtonSegment<StorageLocation>(
                        value: l,
                        label: Text(l.label, textAlign: TextAlign.center),
                      ))
                  .toList(),
              selected: {_draft.location},
              onSelectionChanged: (s) =>
                  setState(() => _draft = _draft.copyWith(location: s.first)),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _draft.isPreparedMeal,
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(isPreparedMeal: v)),
              title: const Text('Fertiges Gericht (Meal Prep)'),
              subtitle: const Text('Wird oben als „Ready to eat“ angepinnt'),
            ),
            // The ownership block is meaningless in a single-user workspace,
            // so it is hidden rather than shown greyed out.
            if (household.isShared) ...[
              const SizedBox(height: 8),
              Text('GEHÖRT', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              _OwnerPicker(
                household: household,
                ownership: _draft.ownership,
                onChanged: (o) =>
                    setState(() => _draft = _draft.copyWith(ownership: o)),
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

  static String _formatDate(DateTime? d) {
    if (d == null) return 'MHD unbekannt';
    return '${d.day.toString().padLeft(2, '0')}.'
        '${d.month.toString().padLeft(2, '0')}.${d.year}';
  }
}

/// Owner + visibility picker, shared by the fridge and the shopping list.
class _OwnerPicker extends StatelessWidget {
  const _OwnerPicker({
    required this.household,
    required this.ownership,
    required this.onChanged,
  });

  final Household household;
  final ItemOwnership ownership;
  final ValueChanged<ItemOwnership> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Haushalt'),
              selected: ownership.isHouseholdOwned,
              onSelected: (_) => onChanged(ownership.copyWith(
                clearOwner: true,
                // A household item cannot be private — nobody would own it.
                visibility: ItemVisibility.household,
              )),
            ),
            for (final member in household.ownerCandidates)
              ChoiceChip(
                label: Text(member.isMe ? 'Ich' : member.name),
                selected: ownership.ownerId == member.userId,
                onSelected: (_) => onChanged(ownership.copyWith(
                  ownerId: member.userId,
                  ownerName: member.name,
                )),
              ),
          ],
        ),
        if (!ownership.isHouseholdOwned)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: ownership.isPrivate,
            onChanged: (v) => onChanged(ownership.copyWith(
              visibility:
                  v ? ItemVisibility.private : ItemVisibility.household,
            )),
            title: const Text('Privat'),
            subtitle: const Text(
              'Nur für die Besitzerin / den Besitzer sichtbar',
            ),
          ),
      ],
    );
  }
}

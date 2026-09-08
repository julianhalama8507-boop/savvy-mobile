import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/fact_knowledge.dart';
import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../../household/state/household_controller.dart';
import '../models/inventory_edit_draft.dart';
import '../models/inventory_models.dart';

/// SPEC-005 Goal 4, corrected by SPEC-022A.3 — the edit sheet for a fridge
/// item.
///
/// Returns the edited [InventoryItemEditDraft], or `null` when the user
/// backs out. Persisting is the caller's job (the controller owns the
/// mutation and the cross-domain sync), so this widget stays a pure form.
///
/// SPEC-022A.3: price/storage/meal-prep start the sheet EMPTY/unselected
/// whenever they are not already [FactKnowledge.known] — never prefilled
/// from a compatibility placeholder the user might mistake for a real,
/// already-confirmed value and unknowingly "save" as one. See
/// [InventoryItemEditDraft.fromEdit] for exactly how the final PATCH is
/// derived from what the user actually touched.
Future<InventoryItemEditDraft?> showItemEditSheet(
  BuildContext context,
  InventoryItem item,
) {
  return showModalBottomSheet<InventoryItemEditDraft>(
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
  late final TextEditingController _name =
      TextEditingController(text: widget.item.itemName);
  late final TextEditingController _amount =
      TextEditingController(text: _trim(widget.item.amount));
  late final TextEditingController _unit =
      TextEditingController(text: widget.item.unit);

  // SPEC-022A.3: empty (never a compatibility placeholder) unless the
  // price is already confirmed -- see the class doc.
  late final TextEditingController _price = TextEditingController(
    text: widget.item.priceKnowledge == FactKnowledge.known
        ? widget.item.pricePerUnit.toStringAsFixed(2)
        : '',
  );

  late DateTime? _expirationDate = widget.item.expirationDate;
  late ItemOwnership _ownership = widget.item.ownership;

  // `null` = no canonical selection -- never defaulted from a
  // compatibility placeholder when not already known.
  late StorageLocation? _selectedLocation =
      widget.item.storageKnowledge == FactKnowledge.known
          ? widget.item.location
          : null;

  // `null` = unspecified -- see above.
  late bool? _selectedMealPrep =
      widget.item.mealPrepKnowledge == FactKnowledge.known
          ? widget.item.isPreparedMeal
          : null;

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
    final priceText = _price.text.trim();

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
    if (priceText.isNotEmpty) {
      final parsedPrice = double.tryParse(priceText.replaceAll(',', '.'));
      if (parsedPrice == null || parsedPrice < 0) {
        setState(() => _error = 'Preis darf nicht negativ sein.');
        return;
      }
    }

    final draft = InventoryItemEditDraft.fromEdit(
      item: widget.item,
      itemName: name,
      category: widget.item.category,
      expirationDate: _expirationDate,
      amount: amount,
      unit: _unit.text.trim().isEmpty ? 'Stk' : _unit.text.trim(),
      ownership: _ownership,
      enteredPriceText: _price.text,
      selectedLocation: _selectedLocation,
      selectedMealPrep: _selectedMealPrep,
    );
    Navigator.of(context).pop(draft);
  }

  Future<void> _pickDate() async {
    // A temporary UI-only default for the calendar's initial view when no
    // date is known yet — this is never itself persisted; only an actual
    // tap-to-select below writes into the state (see the `picked != null`
    // guard). Never invents "today + N days" or any other heuristic.
    final picked = await showDatePicker(
      context: context,
      initialDate: _expirationDate ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (picked != null) {
      setState(() => _expirationDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final household = ref.watch(householdSnapshotProvider);
    final item = widget.item;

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
              decoration: InputDecoration(
                labelText: 'Preis pro Einheit (€)',
                hintText: item.priceKnowledge == FactKnowledge.known
                    ? null
                    : 'z. B. 2,49',
                helperText: item.priceKnowledge == FactKnowledge.legacy
                    ? 'Bisheriger Wert: ${item.pricePerUnit.toStringAsFixed(2)} € · nicht bestätigt'
                    : 'Wird für den Vorratswert verwendet',
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_rounded),
              title: const Text('Haltbar bis'),
              subtitle: Text(_formatDate(_expirationDate)),
              trailing: TextButton(
                onPressed: _pickDate,
                child: const Text('Ändern'),
              ),
            ),
            const SizedBox(height: 4),
            Text('LAGERORT', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            _StorageField(
              knowledge: item.storageKnowledge,
              rawValue: item.location,
              selected: _selectedLocation,
              onChanged: (l) => setState(() => _selectedLocation = l),
            ),
            const SizedBox(height: 12),
            Text('MEAL PREP', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            _MealPrepField(
              knowledge: item.mealPrepKnowledge,
              rawValue: item.isPreparedMeal,
              selected: _selectedMealPrep,
              onChanged: (v) => setState(() => _selectedMealPrep = v),
            ),
            // The ownership block is meaningless in a single-user workspace,
            // so it is hidden rather than shown greyed out.
            if (household.isShared) ...[
              const SizedBox(height: 8),
              Text('GEHÖRT', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              _OwnerPicker(
                household: household,
                ownership: _ownership,
                onChanged: (o) => setState(() => _ownership = o),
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

/// SPEC-022A.3 — the storage-location control.
///
/// A [FactKnowledge.known] item keeps the compact 3-way [SegmentedButton]
/// (a canonical selection is always required and already exists). An
/// UNKNOWN/LEGACY item instead uses [ChoiceChip]s so "nothing selected" is
/// a real, representable state — [SegmentedButton] cannot express that
/// without a fabricated 4th option.
class _StorageField extends StatelessWidget {
  const _StorageField({
    required this.knowledge,
    required this.rawValue,
    required this.selected,
    required this.onChanged,
  });

  final FactKnowledge knowledge;
  final StorageLocation rawValue;
  final StorageLocation? selected;
  final ValueChanged<StorageLocation?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (knowledge == FactKnowledge.known) {
      return SegmentedButton<StorageLocation>(
        segments: StorageLocation.values
            .map((l) => ButtonSegment<StorageLocation>(
                  value: l,
                  label: Text(l.label, textAlign: TextAlign.center),
                ))
            .toList(),
        selected: {selected ?? rawValue},
        onSelectionChanged: (s) => onChanged(s.first),
      );
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final l in StorageLocation.values)
              ChoiceChip(
                label: Text(l.label),
                selected: selected == l,
                onSelected: (_) => onChanged(l),
              ),
          ],
        ),
        if (knowledge == FactKnowledge.legacy) ...[
          const SizedBox(height: 6),
          Text(
            'Bisheriger Wert: ${rawValue.label} · nicht bestätigt',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ],
    );
  }
}

/// SPEC-022A.3 — the meal-prep control.
///
/// A [FactKnowledge.known] item gets a plain confirmed Yes/No toggle
/// (switching between two already-confirmed facts is a supported PATCH
/// transition). An UNKNOWN/LEGACY item gets a genuine tri-state control —
/// "nicht angegeben" is a real, selectable, initial state, never silently
/// coerced into "Nein".
class _MealPrepField extends StatelessWidget {
  const _MealPrepField({
    required this.knowledge,
    required this.rawValue,
    required this.selected,
    required this.onChanged,
  });

  final FactKnowledge knowledge;
  final bool rawValue;
  final bool? selected;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (knowledge == FactKnowledge.known) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: selected ?? rawValue,
        onChanged: onChanged,
        title: const Text('Fertiges Gericht (Meal Prep)'),
        subtitle: const Text('Wird oben als „Ready to eat“ angepinnt'),
      );
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<bool?>(
          segments: const [
            ButtonSegment<bool?>(value: null, label: Text('Nicht angegeben')),
            ButtonSegment<bool?>(value: false, label: Text('Nein')),
            ButtonSegment<bool?>(value: true, label: Text('Ja')),
          ],
          selected: {selected},
          showSelectedIcon: false,
          onSelectionChanged: (s) => onChanged(s.first),
        ),
        if (knowledge == FactKnowledge.legacy) ...[
          const SizedBox(height: 6),
          Text(
            'Bisheriger Wert: ${rawValue ? 'Ja' : 'Nein'} · nicht bestätigt',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ],
    );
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

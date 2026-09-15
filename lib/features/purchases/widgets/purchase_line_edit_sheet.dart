import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../auth/state/session_controller.dart';
import '../../household/models/household_models.dart';
import '../../shopping/models/shopping_models.dart';
import '../../shopping/state/shopping_controller.dart';
import '../models/purchase_draft.dart';
import '../state/purchase_draft_controller.dart';

const List<String> _kCommonUnits = ['Stk', 'g', 'kg', 'ml', 'l', 'Pkg'];

/// Opens a fresh manual line. Converges into the exact same Draft as
/// receipt/barcode input (SPEC-024's "one coherent experience" rule) — this
/// sheet never talks to the backend directly, it only calls
/// [PurchaseDraftController.addManualLine].
Future<void> showManualLineSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const _PurchaseLineForm(initialLine: null),
  );
}

/// Opens the SAME form to resolve/edit an existing draft line — whether it
/// came from a receipt (filling in a missing price), a barcode scan, or an
/// earlier manual entry.
Future<void> showEditLineSheet(BuildContext context, PurchaseDraftLine line) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => _PurchaseLineForm(initialLine: line),
  );
}

class _PurchaseLineForm extends ConsumerStatefulWidget {
  const _PurchaseLineForm({required this.initialLine});

  final PurchaseDraftLine? initialLine;

  @override
  ConsumerState<_PurchaseLineForm> createState() => _PurchaseLineFormState();
}

class _PurchaseLineFormState extends ConsumerState<_PurchaseLineForm> {
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late final TextEditingController _price;
  late String _unit;
  bool? _isFood;
  int? _fulfillsShoppingListItemId;
  late ItemOwnership _ownership;
  String? _error;

  @override
  void initState() {
    super.initState();
    final line = widget.initialLine;
    _name = TextEditingController(text: line?.itemName ?? '');
    _amount = TextEditingController(text: line?.amount?.toString() ?? '');
    _price = TextEditingController(text: line?.lineTotal?.toString() ?? '');
    _unit = line?.unit ?? _kCommonUnits.first;
    _isFood = line?.isFood;
    _fulfillsShoppingListItemId = line?.fulfillsShoppingListItemId;
    _ownership = line?.ownership ?? const ItemOwnership();
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _price.dispose();
    super.dispose();
  }

  double? _parse(String raw) {
    final trimmed = raw.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  void _save() {
    final itemName = _name.text.trim();
    final amount = _parse(_amount.text);
    final lineTotal = _parse(_price.text);

    if (itemName.isEmpty) {
      setState(() => _error = 'Bitte einen Namen eingeben.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Bitte eine gültige Menge eingeben.');
      return;
    }

    final controller = ref.read(purchaseDraftControllerProvider.notifier);
    final existing = widget.initialLine;
    if (existing == null) {
      controller.addManualLine(
        itemName: itemName,
        amount: amount,
        unit: _unit,
        lineTotal: lineTotal,
        isFood: _isFood,
        ownership: _ownership,
        fulfillsShoppingListItemId: _fulfillsShoppingListItemId,
      );
    } else {
      controller.updateLine(
        existing.id,
        (l) => l.copyWith(
          itemName: itemName,
          amount: amount,
          unit: _unit,
          lineTotal: lineTotal,
          clearLineTotal: lineTotal == null,
          isFood: _isFood,
          clearIsFood: _isFood == null,
          ownership: _ownership,
          fulfillsShoppingListItemId: _fulfillsShoppingListItemId,
          clearFulfillsShoppingListItemId: _fulfillsShoppingListItemId == null,
          userInclusionOverride: true,
        ),
      );
    }
    Navigator.of(context).pop();
  }

  List<ShoppingItem> _possibleShoppingMatches(BuildContext context) {
    final query = _name.text.trim().toLowerCase();
    if (query.length < 2) return const [];
    final open = ref.watch(shoppingControllerProvider).valueOrNull?.items ?? const [];
    return open.where((i) {
      if (i.checked) return false;
      final itemNameLower = i.itemName.toLowerCase();
      return itemNameLower.contains(query) || query.contains(itemNameLower);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final matches = _possibleShoppingMatches(context);
    final currentUserId = ref.watch(activeUserIdProvider);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                widget.initialLine == null ? 'Artikel hinzufügen' : 'Artikel bearbeiten',
                style: theme.textTheme.titleLarge,
              ),
              if (widget.initialLine?.rawText != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Von Beleg: "${widget.initialLine!.rawText}"',
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                ),
              ],
              const SizedBox(height: 18),
              TextField(
                controller: _name,
                autofocus: widget.initialLine == null,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(hintText: 'z. B. Vollmilch 1L'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(hintText: 'Menge'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 110,
                    child: DropdownButtonFormField<String>(
                      // `value:` (not the newer `initialValue:`) keeps this
                      // compatible with the project's Flutter SDK floor.
                      // ignore: deprecated_member_use
                      value: _kCommonUnits.contains(_unit) ? _unit : _kCommonUnits.first,
                      dropdownColor: AppColors.surfaceElevated,
                      items: [
                        for (final unit in _kCommonUnits)
                          DropdownMenuItem(value: unit, child: Text(unit)),
                        if (!_kCommonUnits.contains(_unit))
                          DropdownMenuItem(value: _unit, child: Text(_unit)),
                      ],
                      onChanged: (unit) {
                        if (unit != null) setState(() => _unit = unit);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  hintText: 'Preis (optional, unbekannt lassen wenn unklar)',
                  prefixIcon: Icon(Icons.euro_rounded, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 16),
              Text('LEBENSMITTEL?', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _Pill(label: 'Ja', selected: _isFood == true, onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _isFood = true);
                  }),
                  _Pill(label: 'Nein', selected: _isFood == false, onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _isFood = false);
                  }),
                  _Pill(label: 'Unbekannt', selected: _isFood == null, onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _isFood = null);
                  }),
                ],
              ),
              const SizedBox(height: 16),
              Text('WEM GEHÖRT ES?', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _Pill(
                    label: 'Haushalt',
                    selected: _ownership.isHouseholdOwned,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _ownership = const ItemOwnership());
                    },
                  ),
                  _Pill(
                    label: 'Nur ich',
                    selected: !_ownership.isHouseholdOwned,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(
                        () => _ownership = ItemOwnership(
                          ownerId: currentUserId,
                          visibility: ItemVisibility.private,
                        ),
                      );
                    },
                  ),
                ],
              ),
              if (matches.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('PASST ZU DEINER EINKAUFSLISTE', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in matches)
                      _Pill(
                        label: m.itemName,
                        selected: _fulfillsShoppingListItemId == m.id,
                        icon: Icons.checklist_rounded,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(
                            () => _fulfillsShoppingListItemId =
                                _fulfillsShoppingListItemId == m.id ? null : m.id,
                          );
                        },
                      ),
                  ],
                ),
                if (_fulfillsShoppingListItemId != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Dieser Listeneintrag wird beim Bestätigen als erledigt markiert.',
                    style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.check_rounded),
                label: Text(widget.initialLine == null ? 'Hinzufügen' : 'Speichern'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap, this.icon});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primaryAccent.withValues(alpha: 0.18)
              : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? AppColors.primaryAccent : AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: selected ? AppColors.primaryAccent : AppColors.textMuted),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? AppColors.primaryAccent : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

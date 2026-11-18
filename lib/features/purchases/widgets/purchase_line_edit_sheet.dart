import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../auth/state/session_controller.dart';
import '../../household/models/household_models.dart';
import '../../shopping/models/northstar_shopping_models.dart';
import '../../shopping/models/shopping_models.dart';
import '../../shopping/state/northstar_shopping_controller.dart';
import '../../shopping/state/shopping_controller.dart';
import '../models/purchase_draft.dart';
import '../state/purchase_draft_controller.dart';

const List<String> _kCommonUnits = ['Stk', 'g', 'kg', 'ml', 'l', 'Pkg'];

/// Physical units a package SIZE can be stated in (mirrors the backend's
/// `package_size_unit`); a count/"Pkg" is never a package size.
const List<String> _kPackageUnits = ['g', 'kg', 'ml', 'l'];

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

  // Package mode: "N packages of SIZE". amount/unit become the derived
  // total (count × size). Off for plain lines.
  late bool _packageMode;
  late final TextEditingController _packCount;
  late final TextEditingController _packSize;
  late String _packUnit;
  bool? _isFood;
  int? _fulfillsShoppingListItemId;
  String? _fulfillsShoppingNeedId; // never set together with the legacy id
  late ItemOwnership _ownership;
  DateTime? _expiration;
  late bool _expirationIsEstimate;
  String? _error;

  @override
  void initState() {
    super.initState();
    final line = widget.initialLine;
    _name = TextEditingController(text: line?.itemName ?? '');
    _amount = TextEditingController(text: line?.amount?.toString() ?? '');
    _price = TextEditingController(text: line?.lineTotal?.toString() ?? '');
    _unit = line?.unit ?? _kCommonUnits.first;
    _packageMode = line?.hasPackageSize ?? false;
    _packCount = TextEditingController(text: line?.packageCount?.toString() ?? '');
    _packSize = TextEditingController(
      text: line?.packageSizeAmount == null
          ? ''
          : _trimNumber(line!.packageSizeAmount!),
    );
    _packUnit = _kPackageUnits.contains(line?.packageSizeUnit)
        ? line!.packageSizeUnit!
        : _kPackageUnits.first;
    _isFood = line?.isFood;
    _fulfillsShoppingListItemId = line?.fulfillsShoppingListItemId;
    _fulfillsShoppingNeedId = line?.fulfillsShoppingNeedId;
    _ownership = line?.ownership ?? const ItemOwnership();
    _expiration = line?.expirationDate;
    _expirationIsEstimate = line?.expirationIsEstimate ?? false;
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _price.dispose();
    _packCount.dispose();
    _packSize.dispose();
    super.dispose();
  }

  double? _parse(String raw) {
    final trimmed = raw.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  static String _trimNumber(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  int? get _parsedCount {
    final v = int.tryParse(_packCount.text.trim());
    return (v != null && v >= 1) ? v : null;
  }

  double? get _parsedSize {
    final v = _parse(_packSize.text);
    return (v != null && v > 0) ? v : null;
  }

  /// count × size for the live "Gesamt" preview; null while either is unknown.
  double? get _packageTotal =>
      PurchaseDraftLine.totalFromPackages(_parsedCount, _parsedSize);

  void _save() {
    final itemName = _name.text.trim();
    final lineTotal = _parse(_price.text);

    if (itemName.isEmpty) {
      setState(() => _error = 'Bitte einen Namen eingeben.');
      return;
    }

    // Package mode: the canonical amount/unit is the derived TOTAL, never
    // typed or guessed; count and size must both be real numbers.
    final int? packCount = _packageMode ? _parsedCount : null;
    final double? packSize = _packageMode ? _parsedSize : null;
    final double? amount = _packageMode ? _packageTotal : _parse(_amount.text);
    final String unit = _packageMode ? _packUnit : _unit;
    if (_packageMode) {
      if (packCount == null) {
        setState(() => _error = 'Bitte die Anzahl der Packungen eingeben.');
        return;
      }
      if (packSize == null) {
        setState(() => _error = 'Bitte die Packungsgröße eingeben.');
        return;
      }
    } else if (amount == null || amount <= 0) {
      setState(() => _error = 'Bitte eine gültige Menge eingeben.');
      return;
    }

    final controller = ref.read(purchaseDraftControllerProvider.notifier);
    final existing = widget.initialLine;
    if (existing == null) {
      controller.addManualLine(
        itemName: itemName,
        amount: amount!,
        unit: unit,
        packageCount: packCount,
        packageSizeAmount: packSize,
        packageSizeUnit: _packageMode ? _packUnit : null,
        lineTotal: lineTotal,
        isFood: _isFood,
        ownership: _ownership,
        fulfillsShoppingListItemId: _fulfillsShoppingListItemId,
        fulfillsShoppingNeedId: _fulfillsShoppingNeedId,
        expirationDate: _expiration,
      );
    } else {
      controller.updateLine(
        existing.id,
        (l) => l.copyWith(
          itemName: itemName,
          amount: amount,
          unit: unit,
          // Leaving package mode clears the whole triple; in package mode
          // the validated triple replaces the old one.
          clearPackage: !_packageMode,
          packageCount: packCount,
          packageSizeAmount: packSize,
          packageSizeUnit: _packageMode ? _packUnit : null,
          lineTotal: lineTotal,
          clearLineTotal: lineTotal == null,
          isFood: _isFood,
          clearIsFood: _isFood == null,
          ownership: _ownership,
          fulfillsShoppingListItemId: _fulfillsShoppingListItemId,
          clearFulfillsShoppingListItemId: _fulfillsShoppingListItemId == null,
          fulfillsShoppingNeedId: _fulfillsShoppingNeedId,
          clearFulfillsShoppingNeedId: _fulfillsShoppingNeedId == null,
          userInclusionOverride: true,
          expirationDate: _expiration,
          expirationIsEstimate: _expirationIsEstimate,
          clearExpiration: _expiration == null,
        ),
      );
    }
    Navigator.of(context).pop();
  }

  Future<void> _pickExpiration() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiration ?? now.add(const Duration(days: 7)),
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365 * 5)),
    );
    if (picked == null) return;
    setState(() {
      _expiration = picked;
      _expirationIsEstimate = false; // the user's own date
    });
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

  /// Northstar rows this line may be attached to: the row must be made of
  /// EXACTLY ONE Need - an aggregated row (several Needs of one product) has
  /// no single Need to attach a line to, and none is ever picked for the
  /// person. The Need's own product identity is checked by the backend.
  List<({String needId, String label})> _possibleNeedMatches() {
    final query = _name.text.trim().toLowerCase();
    if (query.length < 2) return const [];
    final items =
        ref.watch(northstarShoppingControllerProvider).projection.valueOrNull?.items ??
            const <NorthstarProjectionItem>[];
    return [
      for (final i in items)
        if (i.allocations.length == 1 &&
            (i.displayName.toLowerCase().contains(query) ||
                query.contains(i.displayName.toLowerCase())))
          (needId: i.allocations.single.needId, label: i.displayName),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final matches = _possibleShoppingMatches(context);
    final needMatches = _possibleNeedMatches();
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
              if (_packageMode) ...[
                Text('PACKUNGEN', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _packCount,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Anzahl',
                          // Never assumed to be 1: the receipt printed the
                          // size, the user confirms how many were bought.
                          hintText: 'Anzahl fehlt',
                          hintStyle: _parsedCount == null
                              ? const TextStyle(color: AppColors.warning)
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _packSize,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Größe je Packung',
                          hintText: 'z. B. 500',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 90,
                      child: DropdownButtonFormField<String>(
                        // ignore: deprecated_member_use
                        value: _packUnit,
                        dropdownColor: AppColors.surfaceElevated,
                        items: [
                          for (final unit in _kPackageUnits)
                            DropdownMenuItem(value: unit, child: Text(unit)),
                        ],
                        onChanged: (unit) {
                          if (unit != null) setState(() => _packUnit = unit);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _packageTotal == null
                      ? 'Gesamtmenge unbekannt, bis Anzahl und Größe feststehen.'
                      : 'Gesamt: ${_trimNumber(_packageTotal!)} $_packUnit',
                  key: const ValueKey('package-total'),
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() {
                      // Back to a plain quantity; carry the known total over
                      // so nothing the user confirmed is lost.
                      final total = _packageTotal;
                      if (total != null) {
                        _amount.text = _trimNumber(total);
                        _unit = _packUnit;
                      }
                      _packageMode = false;
                    }),
                    child: const Text('Ohne Packungsgröße erfassen'),
                  ),
                ),
              ] else ...[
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
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() => _packageMode = true),
                    child: const Text('Packungsgröße angeben'),
                  ),
                ),
              ],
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
              Text('HALTBAR BIS', style: theme.textTheme.labelMedium),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _expiration == null
                          ? 'Unbekannt'
                          : _expirationIsEstimate
                              ? 'ca. ${formatDayMonth(_expiration!)} · geschätzt'
                              : formatDayMonth(_expiration!),
                      key: const ValueKey('expiry-label'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: _pickExpiration,
                    child: Text(_expiration == null ? 'Datum angeben' : 'Ändern'),
                  ),
                  if (_expiration != null)
                    TextButton(
                      onPressed: () => setState(() {
                        _expiration = null;
                        _expirationIsEstimate = false;
                      }),
                      child: const Text('Entfernen'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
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
              if (matches.isNotEmpty || needMatches.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('PASST ZU DEINER EINKAUFSLISTE', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    // Legacy list rows: exactly as before (never hidden because a
                    // Need has a similar name - they are separate entries).
                    for (final m in matches)
                      _Pill(
                        label: m.itemName,
                        selected: _fulfillsShoppingListItemId == m.id,
                        icon: Icons.checklist_rounded,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            final selecting = _fulfillsShoppingListItemId != m.id;
                            _fulfillsShoppingListItemId = selecting ? m.id : null;
                            if (selecting) _fulfillsShoppingNeedId = null; // one reference per line
                          });
                        },
                      ),
                    // Needs the Northstar list shows (one Need per row).
                    for (final n in needMatches)
                      _Pill(
                        label: n.label,
                        selected: _fulfillsShoppingNeedId == n.needId,
                        icon: Icons.shopping_cart_outlined,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            final selecting = _fulfillsShoppingNeedId != n.needId;
                            _fulfillsShoppingNeedId = selecting ? n.needId : null;
                            if (selecting) _fulfillsShoppingListItemId = null; // one reference per line
                          });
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
                if (_fulfillsShoppingNeedId != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Dieser Eintrag wird beim Bestätigen abgehakt, soweit die Menge reicht.',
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

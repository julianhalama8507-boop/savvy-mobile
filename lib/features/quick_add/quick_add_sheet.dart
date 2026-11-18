import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/idempotency_key.dart';
import '../auth/state/session_controller.dart';
import '../kitchen/state/inventory_controller.dart';
import '../shopping/data/northstar_shopping_repository.dart';
import '../shopping/models/northstar_shopping_models.dart';
import '../shopping/state/northstar_shopping_controller.dart';
import '../today/state/today_controller.dart';

/// How long the idempotency key of a Quick Add save that did not end cleanly
/// (a timeout: the Need may or may not exist) is reused for the identical
/// entry. A retry inside this window returns the Need the first attempt
/// created instead of creating a second one.
const Duration kQuickAddKeyLifetime = Duration(minutes: 10);

/// Remembers the idempotency key per exact entry (workspace + name + amount +
/// unit + estimate). Same entry -> same key; a changed entry is a different
/// request and gets a fresh key; a confirmed save forgets its key.
class QuickAddAttemptKeys {
  final Map<String, ({String key, DateTime at})> _byEntry = {};

  String keyFor(String entrySignature, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final known = _byEntry[entrySignature];
    if (known != null && at.difference(known.at) < kQuickAddKeyLifetime) {
      return known.key;
    }
    final key = generateIdempotencyKey();
    _byEntry[entrySignature] = (key: key, at: at);
    return key;
  }

  void done(String entrySignature) => _byEntry.remove(entrySignature);
}

final quickAddAttemptKeysProvider = Provider<QuickAddAttemptKeys>(
  (ref) => QuickAddAttemptKeys(),
);

/// SPEC-003.1, Module B — Test-Enablement via Quick-Add.
///
/// One frictionless modal bottom sheet, summoned from the Kitchen, Shopping
/// and Today/Planner tabs, so alpha testers can seed real data on the fly:
///  * Item name (clean text input),
///  * Category (pill selector),
///  * Expiry date (native date picker),
///  * Price / estimated monetary value + amount & unit,
///  * Destination toggle (Kühlschrank vs. Einkaufsliste), pre-selected per
///    tab.
///
/// Saving propagates immediately: the item appears in the local lists, the
/// Today dashboard's live inventory snapshot updates and the budget metrics
/// adjust — no page refresh, no app restart (see the controllers'
/// optimistic `addManualItem` implementations).

/// Where the quick-added item should land.
enum QuickAddTarget {
  inventory('Kühlschrank / Vorrat', Icons.kitchen_rounded),
  shoppingList('Einkaufsliste', Icons.shopping_cart_rounded);

  const QuickAddTarget(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Supermarket category taxonomy for manual entries (aligned with the
/// backend `savvy/catalog.py` naming so [StorageLocation.of] classifies
/// fridge vs. pantry correctly).
const List<String> quickAddCategories = [
  'Obst & Gemüse',
  'Kühlregal',
  'Fleisch & Fisch',
  'Tiefkühl',
  'Backwaren',
  'Vorrat',
  'Getränke',
  'Haushalt',
  'Sonstiges',
];

/// Opens the Quick-Add sheet with the tab-appropriate default destination.
Future<void> showQuickAddSheet(
  BuildContext context, {
  QuickAddTarget initialTarget = QuickAddTarget.inventory,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => QuickAddSheet(initialTarget: initialTarget),
  );
}

class QuickAddSheet extends ConsumerStatefulWidget {
  const QuickAddSheet({super.key, required this.initialTarget});

  final QuickAddTarget initialTarget;

  @override
  ConsumerState<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends ConsumerState<QuickAddSheet> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _price = TextEditingController();
  final TextEditingController _amount = TextEditingController(text: '1');

  late QuickAddTarget _target = widget.initialTarget;
  String _category = quickAddCategories.first;
  String _unit = 'Stk';
  DateTime _expiry = DateTime.now().add(const Duration(days: 5));
  bool _saving = false;
  String? _error;

  static const List<String> _units = ['Stk', 'g', 'kg', 'ml', 'l', 'Pkg'];

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Mindesthaltbarkeitsdatum',
      builder:
          (context, child) => Theme(
            data: Theme.of(context).copyWith(
              colorScheme: Theme.of(
                context,
              ).colorScheme.copyWith(surface: AppColors.surfaceElevated),
            ),
            child: child!,
          ),
    );
    if (picked != null && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _expiry = picked);
    }
  }

  double _parseNumber(String raw, {double fallback = 0}) {
    final normalized = raw.trim().replaceAll(',', '.');
    return double.tryParse(normalized) ?? fallback;
  }

  /// After a household Quick Add: open the existing Shopping list on the
  /// "Haushalt" tab and bring it up to date (Today's tile reads the same
  /// controller). A resident controller is switched directly; otherwise the
  /// next one starts on "Haushalt".
  void _revealHouseholdList() {
    ref.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
    if (ref.exists(northstarShoppingControllerProvider)) {
      unawaited(
        ref
            .read(northstarShoppingControllerProvider.notifier)
            .showScope(NorthstarShoppingScope.household),
      );
    } else {
      ref.read(northstarPendingScopeProvider.notifier).state =
          NorthstarShoppingScope.household;
    }
    if (ref.exists(todayControllerProvider)) {
      unawaited(ref.read(todayControllerProvider.notifier).refresh());
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Bitte gib dem Artikel einen Namen.');
      return;
    }
    final amount = _parseNumber(_amount.text, fallback: 1);
    final price = _parseNumber(_price.text);
    if (amount <= 0) {
      setState(() => _error = 'Die Menge muss größer als 0 sein.');
      return;
    }
    if (price < 0) {
      setState(() => _error = 'Der Preis darf nicht negativ sein.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      switch (_target) {
        case QuickAddTarget.inventory:
          await ref
              .read(inventoryControllerProvider.notifier)
              .addManualItem(
                itemName: name,
                category: _category,
                expirationDate: _expiry,
                amount: amount,
                unit: _unit,
                pricePerUnit: amount <= 0 ? price : price / amount,
              );
        case QuickAddTarget.shoppingList:
          // A household-owned Need on the list the Northstar surface shows
          // (the legacy list row was invisible there). The price stays
          // optional: empty = none; it is the person's own ESTIMATE for the
          // whole amount and is never booked as a purchase or an expense.
          final workspaceId = ref.read(activeWorkspaceIdProvider);
          final estimate = _price.text.trim().isEmpty ? null : price;
          final entry = '$workspaceId|$name|$amount|$_unit|${estimate ?? '-'}';
          final keys = ref.read(quickAddAttemptKeysProvider);
          await ref
              .read(northstarShoppingRepositoryProvider)
              .createManualNeed(
                workspaceId,
                itemName: name,
                amount: amount,
                unit: _unit,
                idempotencyKey: keys.keyFor(entry),
                estimatedTotalPrice: estimate,
              );
          keys.done(entry);
          _revealHouseholdList();
      }
      if (!mounted) return;
      HapticFeedback.lightImpact();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _target == QuickAddTarget.inventory
                ? '„$name“ im Vorrat — Inventar-Wert & Radar aktualisiert.'
                : '„$name“ auf der Einkaufsliste.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            e is ApiException
                ? e.message
                : 'Der Artikel konnte nicht gespeichert werden.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final expiryLabel =
        '${_expiry.day.toString().padLeft(2, '0')}.'
        '${_expiry.month.toString().padLeft(2, '0')}.${_expiry.year}';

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
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: AppColors.accentGradient,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Artikel hinzufügen',
                          style: theme.textTheme.titleLarge,
                        ),
                        Text(
                          'Manuelle Testdaten für die Closed Alpha.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _TargetToggle(
                target: _target,
                onChanged: (t) {
                  HapticFeedback.selectionClick();
                  setState(() => _target = t);
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'z. B. Griechischer Joghurt',
                  prefixIcon: Icon(
                    Icons.edit_outlined,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // The category only matters for the pantry (storage location /
              // inventory category). A shopping-list Need carries none, so the
              // pills would be a control without effect there. The selection is
              // kept in state, so switching back restores it.
              if (_target == QuickAddTarget.inventory) ...[
                Text('KATEGORIE', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final category in quickAddCategories)
                      _CategoryPill(
                        label: category,
                        selected: category == _category,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _category = category);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('MENGE', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(hintText: '1'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('EINHEIT', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          // `value:` (not the newer `initialValue:`) keeps
                          // the widget compatible with the project's Flutter
                          // SDK floor (Dart ^3.7.2).
                          // ignore: deprecated_member_use
                          value: _unit,
                          dropdownColor: AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(14),
                          items: [
                            for (final unit in _units)
                              DropdownMenuItem(value: unit, child: Text(unit)),
                          ],
                          onChanged: (unit) {
                            if (unit != null) setState(() => _unit = unit);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_target == QuickAddTarget.inventory) ...[
                Text('MINDESTHALTBAR BIS', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                InkWell(
                  onTap: _pickExpiry,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 15,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.event_rounded,
                          size: 20,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          expiryLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: AppColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Text(
                _target == QuickAddTarget.inventory
                    ? 'PREIS / WARENWERT (€)'
                    : 'GESCHÄTZTER PREIS (€)',
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  hintText: 'z. B. 2,49',
                  prefixIcon: Icon(
                    Icons.euro_rounded,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.error,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon:
                    _saving
                        ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                        : const Icon(Icons.check_rounded),
                label: Text(_saving ? 'Speichern …' : 'Artikel speichern'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sleek segmented destination toggle.
class _TargetToggle extends StatelessWidget {
  const _TargetToggle({required this.target, required this.onChanged});

  final QuickAddTarget target;
  final ValueChanged<QuickAddTarget> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          for (final option in QuickAddTarget.values)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(option),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    gradient:
                        option == target ? AppColors.accentGradient : null,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        option.icon,
                        size: 16,
                        color:
                            option == target
                                ? Colors.white
                                : AppColors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color:
                                option == target
                                    ? Colors.white
                                    : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color:
              selected
                  ? AppColors.primaryAccent.withValues(alpha: 0.18)
                  : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AppColors.primaryAccent : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? AppColors.primaryAccent : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

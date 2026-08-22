import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../household/models/household_models.dart';
import '../../household/state/household_controller.dart';
import '../models/finance_models.dart';
import '../state/finance_controller.dart';

/// SPEC-014B — the real "add expense" entry point. Did not exist before
/// this: the backend has had `POST /finance/{ws}/expenses` since Stage 4,
/// but no Flutter screen ever called it.
///
/// One sheet, one clear decision at a time — never a spreadsheet:
///  * amount / description / category,
///  * who paid (defaults to the current member; any active member,
///    including an account-less one, can be picked instead),
///  * who shares this — explicit multi-select, nothing pre-selected, plus
///    an explicit "Alle" shortcut. Leaving this empty makes it a personal
///    expense: it still counts toward Finance spending, it just creates no
///    ledger debt (see `ExpenseSplitInput` doc).
///  * Equal vs. exact split, only shown once participants are chosen.
///
/// The backend is the sole authority on the resulting split/balances —
/// this sheet only ever submits the user's intent (see
/// `ExpenseSplitInput.toRequestJson`); any "who owes what" preview shown
/// here is just that, a preview.
Future<void> showAddExpenseSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const AddExpenseSheet(),
  );
}

enum _SplitMode { equal, exact }

class AddExpenseSheet extends ConsumerStatefulWidget {
  const AddExpenseSheet({super.key});

  @override
  ConsumerState<AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<AddExpenseSheet> {
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final TextEditingController _category = TextEditingController();
  final Map<String, TextEditingController> _exactShareControllers = {};

  String? _payerMemberId;
  final Set<String> _participantIds = {};
  _SplitMode _mode = _SplitMode.equal;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _category.dispose();
    for (final c in _exactShareControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  double _parseAmount(String raw) {
    final normalized = raw.trim().replaceAll(',', '.');
    return double.tryParse(normalized) ?? 0;
  }

  TextEditingController _shareControllerFor(String memberId) =>
      _exactShareControllers.putIfAbsent(memberId, () => TextEditingController());

  void _toggleParticipant(String memberId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_participantIds.contains(memberId)) {
        _participantIds.remove(memberId);
        _exactShareControllers.remove(memberId)?.dispose();
      } else {
        _participantIds.add(memberId);
      }
    });
  }

  void _selectEveryone(List<HouseholdMember> activeMembers) {
    HapticFeedback.selectionClick();
    setState(() {
      _participantIds
        ..clear()
        ..addAll(activeMembers.map((m) => m.id));
    });
  }

  Future<void> _save(String currentMemberId) async {
    final amount = _parseAmount(_amount.text);
    final description = _description.text.trim();
    if (amount <= 0) {
      setState(() => _error = 'Der Betrag muss größer als 0 sein.');
      return;
    }
    if (description.isEmpty) {
      setState(() => _error = 'Bitte gib eine kurze Beschreibung ein.');
      return;
    }

    ExpenseSplitInput? split;
    if (_participantIds.isNotEmpty) {
      if (_mode == _SplitMode.equal) {
        split = EqualSplitInput(_participantIds.toList());
      } else {
        final shares = <String, double>{
          for (final id in _participantIds) id: _parseAmount(_shareControllerFor(id).text),
        };
        final sum = shares.values.fold<double>(0, (a, b) => a + b);
        if ((sum - amount).abs() > 0.005) {
          setState(
            () => _error = 'Anteile summieren sich auf ${sum.toStringAsFixed(2)} €, '
                'nicht auf ${amount.toStringAsFixed(2)} €.',
          );
          return;
        }
        split = ExactSplitInput(shares);
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final payer = _payerMemberId ?? currentMemberId;
      await ref.read(financeControllerProvider.notifier).createExpense(
            amount: amount,
            description: description,
            category: _category.text.trim().isEmpty ? null : _category.text.trim(),
            payerMemberId: payer == currentMemberId ? null : payer,
            split: split,
          );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            split == null
                ? '${amount.toStringAsFixed(2)} € gespeichert.'
                : '${amount.toStringAsFixed(2)} € gespeichert und aufgeteilt.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Ausgabe konnte nicht gespeichert werden.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final household = ref.watch(householdSnapshotProvider);
    final activeMembers = household.activeMembers;
    final currentMemberId = household.currentMemberId;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final amountValue = _parseAmount(_amount.text);
    final equalPreview = _participantIds.isEmpty
        ? 0.0
        : amountValue / _participantIds.length;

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
                    child: const Icon(Icons.receipt_long_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Ausgabe erfassen', style: theme.textTheme.titleLarge),
                        Text(
                          'Zählt fürs Budget — geteilt nur, wenn du es festlegst.',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  hintText: 'z. B. 42,50',
                  prefixIcon: Icon(Icons.euro_rounded, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _description,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'z. B. Wocheneinkauf',
                  prefixIcon: Icon(Icons.edit_outlined, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _category,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Kategorie (optional)',
                  prefixIcon: Icon(Icons.label_outline_rounded, color: AppColors.textMuted),
                ),
              ),
              if (household.isShared) ...[
                const SizedBox(height: 18),
                Text('WER HAT BEZAHLT?', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final member in activeMembers)
                      _Pill(
                        label: member.isMe ? 'Ich' : member.name,
                        selected: (_payerMemberId ?? currentMemberId) == member.id,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _payerMemberId = member.id);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text('WER TEILT SICH DAS?', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final member in activeMembers)
                      _Pill(
                        label: member.isMe ? 'Ich' : member.name,
                        selected: _participantIds.contains(member.id),
                        onTap: () => _toggleParticipant(member.id),
                      ),
                    if (activeMembers.length > 1)
                      _Pill(
                        label: 'Alle',
                        selected: _participantIds.length == activeMembers.length &&
                            activeMembers.isNotEmpty,
                        onTap: () => _selectEveryone(activeMembers),
                        icon: Icons.groups_rounded,
                      ),
                  ],
                ),
                if (_participantIds.isEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Nur für dich — keine Aufteilung, keine Schulden.',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ] else ...[
                  const SizedBox(height: 14),
                  _SplitModeToggle(
                    mode: _mode,
                    onChanged: (m) {
                      HapticFeedback.selectionClick();
                      setState(() => _mode = m);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _SplitMode.equal)
                    Text(
                      'Je ${_participantIds.length} Person(en): '
                      '${equalPreview.toStringAsFixed(2)} € (Vorschau)',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final id in _participantIds)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(_memberLabel(activeMembers, id)),
                                ),
                                SizedBox(
                                  width: 110,
                                  child: TextField(
                                    controller: _shareControllerFor(id),
                                    keyboardType: const TextInputType.numberWithOptions(
                                        decimal: true),
                                    decoration: const InputDecoration(
                                      hintText: '0,00',
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Builder(builder: (context) {
                          final entered = _participantIds
                              .map((id) => _parseAmount(_shareControllerFor(id).text))
                              .fold<double>(0, (a, b) => a + b);
                          final remaining = amountValue - entered;
                          return Text(
                            'Rest: ${remaining.toStringAsFixed(2)} €',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: remaining.abs() < 0.005
                                  ? AppColors.success
                                  : AppColors.warning,
                            ),
                          );
                        }),
                      ],
                    ),
                ],
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : () => _save(currentMemberId),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(_saving ? 'Speichern …' : 'Ausgabe speichern'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _memberLabel(List<HouseholdMember> members, String memberId) {
  for (final m in members) {
    if (m.id == memberId) return m.isMe ? 'Ich' : m.name;
  }
  return '?';
}

class _SplitModeToggle extends StatelessWidget {
  const _SplitModeToggle({required this.mode, required this.onChanged});

  final _SplitMode mode;
  final ValueChanged<_SplitMode> onChanged;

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
          for (final option in _SplitMode.values)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(option),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    gradient: option == mode ? AppColors.accentGradient : null,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Text(
                    option == _SplitMode.equal ? 'Gleich aufteilen' : 'Individuell',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: option == mode ? Colors.white : AppColors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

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
          border: Border.all(
            color: selected ? AppColors.primaryAccent : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14,
                  color: selected ? AppColors.primaryAccent : AppColors.textMuted),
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

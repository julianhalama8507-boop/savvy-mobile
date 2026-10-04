import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/world_palette.dart';
import '../../../../core/theme/app_colors.dart';
import '../models/northstar_meal_models.dart';
import '../state/northstar_meal_controller.dart';

/// Opens the edit flow for the currently selected meal. Every change is
/// validated by the backend; nothing is persisted until the user chose
/// "Nur diesmal" or "Dauerhaft" (asked exactly once).
Future<void> showMealEditSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const MealEditSheet(),
  );
}

class _Pending {
  double? quantity;
  String? replacement;
  String? replacementName;
}

class MealEditSheet extends ConsumerStatefulWidget {
  const MealEditSheet({super.key});

  @override
  ConsumerState<MealEditSheet> createState() => _MealEditSheetState();
}

class _MealEditSheetState extends ConsumerState<MealEditSheet> {
  final Map<int, _Pending> _pending = {};
  final Map<int, TextEditingController> _fields = {};
  final Map<int, List<SwapCandidate>> _candidates = {};
  final Set<int> _loadingCandidates = {};
  String? _error;

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  MealCard? get _meal => ref
      .read(northstarMealControllerProvider)
      .slots[ref.read(northstarMealControllerProvider).selected]
      ?.valueOrNull
      ?.meal;

  TextEditingController _field(MealLine line) => _fields.putIfAbsent(
        line.position,
        () => TextEditingController(text: formatEditAmount(line.quantity)),
      );

  static String formatEditAmount(double v) => (v == v.roundToDouble()
          ? v.toStringAsFixed(0)
          : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), ''))
      .replaceAll('.', ',');

  void _onQuantity(MealLine line, String text) {
    final parsed = double.tryParse(text.trim().replaceAll(',', '.'));
    setState(() {
      _error = null;
      if (parsed == null || parsed == line.quantity) {
        final p = _pending[line.position];
        if (p != null) {
          p.quantity = null;
          if (p.replacement == null) _pending.remove(line.position);
        }
      } else {
        (_pending[line.position] ??= _Pending()).quantity = parsed;
      }
    });
  }

  Future<void> _loadCandidates(MealLine line) async {
    if (_candidates.containsKey(line.position) || _loadingCandidates.contains(line.position)) return;
    setState(() => _loadingCandidates.add(line.position));
    try {
      final found =
          await ref.read(northstarMealControllerProvider.notifier).swapCandidates(line.position);
      if (!mounted) return;
      setState(() {
        _candidates[line.position] = found;
        _loadingCandidates.remove(line.position);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingCandidates.remove(line.position);
        _error = 'Ersatzvorschläge konnten nicht geladen werden.';
      });
    }
  }

  void _pick(MealLine line, SwapCandidate? candidate) {
    setState(() {
      _error = null;
      if (candidate == null) {
        final p = _pending[line.position];
        if (p != null) {
          p.replacement = null;
          p.replacementName = null;
          if (p.quantity == null) _pending.remove(line.position);
        }
      } else {
        final p = _pending[line.position] ??= _Pending();
        p.replacement = candidate.productKey;
        p.replacementName = candidate.displayName;
      }
    });
  }

  List<MealEditChange> _changes() => [
        for (final entry in _pending.entries)
          if (entry.value.replacement != null)
            MealEditChange.swap(
              position: entry.key,
              replacementProductKey: entry.value.replacement!,
              quantity: entry.value.quantity,
            )
          else if (entry.value.quantity != null)
            MealEditChange.quantity(position: entry.key, quantity: entry.value.quantity!),
      ];

  Future<MealEditMode?> _askMode() => showDialog<MealEditMode>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Wie soll die Änderung gelten?'),
          content: const Text(
            'Nur diesmal ändert dieses Essen. Dauerhaft speichert deine Version '
            'für künftige Vorschläge – das Originalrezept bleibt unverändert.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen'),
            ),
            TextButton(
              key: const Key('meal-edit-one-time'),
              onPressed: () => Navigator.pop(context, MealEditMode.oneTime),
              child: const Text('Nur diesmal'),
            ),
            FilledButton(
              key: const Key('meal-edit-permanent'),
              onPressed: () => Navigator.pop(context, MealEditMode.permanent),
              child: const Text('Dauerhaft'),
            ),
          ],
        ),
      );

  Future<bool> _confirmLimited() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Eingeschränkt austauschbar'),
          content: const Text(
            'Diese Zutat lässt sich nur eingeschränkt ersetzen. Das Ergebnis kann '
            'anders schmecken oder sich anders zubereiten. Trotzdem ersetzen?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              key: const Key('meal-edit-confirm-limited'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Ersetzen'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _apply() async {
    final changes = _changes();
    if (changes.isEmpty) return;
    final mode = await _askMode();
    if (mode == null || !mounted) return;
    final controller = ref.read(northstarMealControllerProvider.notifier);
    var result = await controller.editMeal(changes: changes, mode: mode);
    if (!mounted) return;
    if (result?.status == MealEditStatus.confirmationRequired) {
      if (!await _confirmLimited() || !mounted) return;
      result = await controller.editMeal(changes: changes, mode: mode, confirmLimited: true);
      if (!mounted) return;
    }
    switch (result?.status) {
      case MealEditStatus.applied:
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(mode == MealEditMode.permanent
              ? 'Deine Version ist gespeichert.'
              : 'Änderung gilt für dieses Essen.'),
        ));
      case MealEditStatus.rejected || MealEditStatus.stale:
        setState(() => _error = mealReasonMessage(result?.reason));
      case MealEditStatus.confirmationRequired:
        break;
      case null:
        setState(() => _error = ref.read(northstarMealControllerProvider).actionError ??
            'Das hat gerade nicht geklappt.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = SavvyWorld.dashboard.accent;
    final busy = ref.watch(northstarMealControllerProvider.select((s) => s.busy));
    final meal = _meal;
    if (meal == null) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Essen ändern',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  for (final line in meal.lines)
                    ExpansionTile(
                      key: Key('meal-edit-line-${line.position}'),
                      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                      onExpansionChanged: (open) {
                        if (open && line.canBeSwapped) _loadCandidates(line);
                      },
                      title: Text(
                        _pending[line.position]?.replacementName ?? line.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight:
                              _pending.containsKey(line.position) ? FontWeight.w800 : FontWeight.w500,
                          color: _pending.containsKey(line.position) ? accent : null,
                        ),
                      ),
                      subtitle: Text(
                        '${formatEditAmount(line.quantity)} ${line.unit}',
                        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          key: Key('meal-edit-quantity-${line.position}'),
                          controller: _field(line),
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Menge (${line.unit})',
                          ),
                          onChanged: (t) => _onQuantity(line, t),
                        ),
                        const SizedBox(height: 8),
                        if (!line.canBeSwapped)
                          Text(
                            'Diese Zutat lässt sich nicht ersetzen.',
                            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                          )
                        else if (_loadingCandidates.contains(line.position))
                          const LinearProgressIndicator()
                        else if ((_candidates[line.position] ?? const []).isEmpty)
                          Text(
                            'Für diese Zutat gibt es gerade keinen sicheren Ersatz.',
                            key: Key('meal-edit-no-candidates-${line.position}'),
                            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final c in _candidates[line.position]!)
                                ChoiceChip(
                                  key: Key('meal-edit-candidate-${c.productKey}'),
                                  label: Text(c.requiresConfirmation
                                      ? '${c.displayName} (eingeschränkt)'
                                      : c.displayName),
                                  selected: _pending[line.position]?.replacement == c.productKey,
                                  onSelected: (on) => _pick(line, on ? c : null),
                                ),
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  _error!,
                  key: const Key('meal-edit-error'),
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                key: const Key('meal-edit-apply'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: accent,
                  foregroundColor: AppColors.background,
                ),
                onPressed: busy || _pending.isEmpty ? null : _apply,
                child: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_pending.isEmpty ? 'Änderung wählen' : 'Anwenden (${_pending.length})'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

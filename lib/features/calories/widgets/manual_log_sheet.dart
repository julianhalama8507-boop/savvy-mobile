import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../models/calories_models.dart';
import '../state/calories_controller.dart';

/// Opens the manual food-log sheet. Returns once the sheet is dismissed;
/// the caller doesn't need the result — success feedback and refreshing are
/// handled inside via [CaloriesUiController].
Future<void> showManualLogSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: const _ManualLogSheet(),
    ),
  );
}

class _ManualLogSheet extends ConsumerStatefulWidget {
  const _ManualLogSheet();

  @override
  ConsumerState<_ManualLogSheet> createState() => _ManualLogSheetState();
}

class _ManualLogSheetState extends ConsumerState<_ManualLogSheet> {
  final _name = TextEditingController();
  final _kcal = TextEditingController();
  final _grams = TextEditingController();
  final _carbs = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();

  String? _validationError;

  @override
  void dispose() {
    _name.dispose();
    _kcal.dispose();
    _grams.dispose();
    _carbs.dispose();
    _protein.dispose();
    _fat.dispose();
    super.dispose();
  }

  double? _parse(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed.replaceAll(',', '.'));
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final kcal = _parse(_kcal.text);

    if (name.isEmpty) {
      setState(() => _validationError = 'Bitte einen Namen eingeben.');
      return;
    }
    if (kcal == null || kcal <= 0) {
      setState(() => _validationError = 'Bitte gültige Kalorien eingeben.');
      return;
    }
    // Macro fields are optional, but if the person typed something in one
    // of them it must parse — silently dropping a typo'd macro would send
    // a different number than what they meant to log.
    for (final field in [_grams, _carbs, _protein, _fat]) {
      if (field.text.trim().isNotEmpty && _parse(field.text) == null) {
        setState(() => _validationError = 'Bitte gültige Zahlen eingeben.');
        return;
      }
    }

    setState(() => _validationError = null);

    final request = FoodLogRequest(
      name: name,
      kcal: kcal,
      grams: _parse(_grams.text),
      source: 'manual',
      carbsG: _parse(_carbs.text),
      proteinG: _parse(_protein.text),
      fatG: _parse(_fat.text),
    );

    final ok =
        await ref.read(caloriesUiControllerProvider.notifier).submitManualLog(request);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ui = ref.watch(caloriesUiControllerProvider);
    final error = _validationError ?? ui.submitError;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Eintrag hinzufügen', style: theme.textTheme.titleLarge),
          const SizedBox(height: Spacing.xs),
          Text(
            'Kalorien manuell loggen — Makros sind optional.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: Spacing.lg),
          TextField(
            controller: _name,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Was hast du gegessen?'),
          ),
          const SizedBox(height: Spacing.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _kcal,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration: const InputDecoration(labelText: 'Kalorien (kcal)'),
                ),
              ),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: TextField(
                  controller: _grams,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration:
                      const InputDecoration(labelText: 'Menge (g, optional)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.md),
          Text('MAKROS (OPTIONAL)', style: theme.textTheme.labelMedium),
          const SizedBox(height: Spacing.sm),
          Row(
            children: [
              Expanded(child: _macroField(_carbs, 'Carbs (g)')),
              const SizedBox(width: Spacing.sm),
              Expanded(child: _macroField(_protein, 'Protein (g)')),
              const SizedBox(width: Spacing.sm),
              Expanded(child: _macroField(_fat, 'Fett (g)')),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: Spacing.md),
            Text(error, style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.error)),
          ],
          const SizedBox(height: Spacing.xl),
          SizedBox(
            width: double.infinity,
            child: AnimatedSwitcher(
              duration: Motion.fast,
              child: FilledButton(
                key: ValueKey(ui.isSubmitting),
                onPressed: ui.isSubmitting ? null : _submit,
                child: ui.isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Loggen'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _macroField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      decoration: InputDecoration(labelText: label),
    );
  }
}

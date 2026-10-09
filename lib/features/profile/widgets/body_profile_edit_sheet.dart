import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../onboarding/models/onboarding_models.dart'
    show ActivityLevel, BodyProfileBounds, CalculationSex;
import '../../onboarding/widgets/spring_selection_tile.dart';
import '../models/profile_models.dart';

/// The five fields `PUT /users/me/body-profile` requires. A plain value
/// holder for the sheet's return value — persisting it is the caller's job.
class BodyProfileDraft {
  const BodyProfileDraft({
    required this.age,
    required this.heightCm,
    required this.weightKg,
    required this.activityLevel,
    required this.calculationSex,
  });

  final int age;
  final double heightCm;
  final double weightKg;
  final ActivityLevel activityLevel;
  final CalculationSex calculationSex;
}

/// Edit sheet for age / height / weight / activity level (SPEC-015A).
/// Validation bounds mirror the backend exactly ([BodyProfileBounds], the
/// same constants the onboarding step already validates against) — no
/// separate client-side rule set invented here.
Future<BodyProfileDraft?> showBodyProfileEditSheet(
  BuildContext context,
  BodyProfile? current,
) {
  return showModalBottomSheet<BodyProfileDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _BodyProfileEditSheet(current: current),
    ),
  );
}

class _BodyProfileEditSheet extends StatefulWidget {
  const _BodyProfileEditSheet({required this.current});

  final BodyProfile? current;

  @override
  State<_BodyProfileEditSheet> createState() => _BodyProfileEditSheetState();
}

class _BodyProfileEditSheetState extends State<_BodyProfileEditSheet> {
  late final TextEditingController _age =
      TextEditingController(text: widget.current?.age.toString());
  late final TextEditingController _heightCm =
      TextEditingController(text: widget.current?.heightCm.toStringAsFixed(0));
  late final TextEditingController _weightKg =
      TextEditingController(text: widget.current?.weightKg.toStringAsFixed(1));
  ActivityLevel? _activityLevel;
  CalculationSex? _calculationSex;
  String? _error;

  @override
  void initState() {
    super.initState();
    _activityLevel = widget.current?.activityLevel;
    // `null` for a body profile written before this field existed — never
    // guessed; the user must make an explicit choice, same as a fresh
    // onboarding user (see BodyProfile.calculationSex's doc comment).
    _calculationSex = widget.current?.calculationSex;
  }

  @override
  void dispose() {
    _age.dispose();
    _heightCm.dispose();
    _weightKg.dispose();
    super.dispose();
  }

  void _submit() {
    final age = int.tryParse(_age.text.trim());
    final heightCm = double.tryParse(_heightCm.text.trim().replaceAll(',', '.'));
    final weightKg = double.tryParse(_weightKg.text.trim().replaceAll(',', '.'));
    final activityLevel = _activityLevel;

    if (age == null || age < BodyProfileBounds.minAge || age > BodyProfileBounds.maxAge) {
      setState(() => _error =
          'Alter muss zwischen ${BodyProfileBounds.minAge} und ${BodyProfileBounds.maxAge} liegen.');
      return;
    }
    if (heightCm == null ||
        heightCm < BodyProfileBounds.minHeightCm ||
        heightCm > BodyProfileBounds.maxHeightCm) {
      setState(() => _error =
          'Größe muss zwischen ${BodyProfileBounds.minHeightCm.toStringAsFixed(0)} und '
          '${BodyProfileBounds.maxHeightCm.toStringAsFixed(0)} cm liegen.');
      return;
    }
    if (weightKg == null ||
        weightKg < BodyProfileBounds.minWeightKg ||
        weightKg > BodyProfileBounds.maxWeightKg) {
      setState(() => _error =
          'Gewicht muss zwischen ${BodyProfileBounds.minWeightKg.toStringAsFixed(0)} und '
          '${BodyProfileBounds.maxWeightKg.toStringAsFixed(0)} kg liegen.');
      return;
    }
    if (activityLevel == null) {
      setState(() => _error = 'Bitte ein Aktivitätslevel auswählen.');
      return;
    }
    final calculationSex = _calculationSex;
    if (calculationSex == null) {
      setState(() => _error = 'Bitte eine Angabe für die Kalorienberechnung auswählen.');
      return;
    }

    Navigator.of(context).pop(BodyProfileDraft(
      age: age,
      heightCm: heightCm,
      weightKg: weightKg,
      activityLevel: activityLevel,
      calculationSex: calculationSex,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            Text('Körperdaten bearbeiten', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _age,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Alter', suffixText: 'Jahre'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _heightCm,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^[0-9]*[.,]?[0-9]*$')),
                    ],
                    decoration: const InputDecoration(labelText: 'Größe', suffixText: 'cm'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _weightKg,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^[0-9]*[.,]?[0-9]*$')),
              ],
              decoration: const InputDecoration(labelText: 'Gewicht', suffixText: 'kg'),
            ),
            const SizedBox(height: 20),
            Text('Aktivitätslevel', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            ...ActivityLevel.values.map(
              (level) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SpringSelectionTile(
                  label: level.label,
                  subtitle: level.subtitle,
                  selected: _activityLevel == level,
                  onTap: () => setState(() => _activityLevel = level),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('Für die Kalorienberechnung', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Wird nur für deine Kalorienberechnung verwendet.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            ...CalculationSex.values.map(
              (sex) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SpringSelectionTile(
                  label: sex.label,
                  selected: _calculationSex == sex,
                  onTap: () => setState(() => _calculationSex = sex),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 4),
              Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: 12),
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
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

/// SPEC-011C — collects the real fields
/// `savvy.domain.profile.schemas.BodyProfileIn` requires
/// (age / height_cm / weight_kg / activity_level), persisted via
/// `PUT /users/me/body-profile` when the user taps "Weiter" (see
/// `OnboardingFlowController._persistCurrentStepIfNeeded`).
///
/// No default values are pre-filled and no value is invented — every
/// field starts empty; "Weiter" stays disabled until all four are present
/// and within the same bounds the backend itself enforces
/// ([BodyProfileBounds]).
///
/// SPEC-011C correction pass (CTO review):
///  * Clearing a field now genuinely clears the draft value (finding 2) —
///    every keystroke re-parses and always calls the controller setter
///    with the result, including `null` for empty/invalid input, instead
///    of only calling it when parsing happens to succeed.
///  * Changing any field here invalidates an existing nutrition baseline
///    preview/confirmation (finding 1) — enforced in the controller
///    setters themselves (`OnboardingFlowController.setAge` etc.), not
///    duplicated here.
///  * Height/weight accept German decimal-comma input ("80,5") in addition
///    to a period, normalized before parsing — this device is tested on a
///    German Android locale.
///  * No longer renders `stepError` inline — that's the bottom bar's job
///    only (finding 7, duplicate error rendering).
class BodyProfileStep extends ConsumerWidget {
  const BodyProfileStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return OnboardingStepScaffold(
      title: 'Dein Körperprofil',
      subtitle:
          'Damit dein Kalorien- und Nährstoffziel wirklich zu dir passt — keine Standardwerte.',
      children: [
        Row(
          children: [
            Expanded(
              child: _NumberField(
                label: 'Alter',
                suffix: 'Jahre',
                allowDecimal: false,
                initialValue: draft.age?.toString(),
                onChanged: (v) => controller.setAge(_parseInt(v)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _NumberField(
                label: 'Größe',
                suffix: 'cm',
                initialValue: draft.heightCm?.toStringAsFixed(0),
                onChanged: (v) => controller.setHeightCm(_parseGermanDouble(v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _NumberField(
          label: 'Gewicht',
          suffix: 'kg',
          initialValue: draft.weightKg?.toStringAsFixed(1),
          onChanged: (v) => controller.setWeightKg(_parseGermanDouble(v)),
        ),
        const SizedBox(height: 22),
        Text('Aktivitätslevel', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Alltag + Sport zusammen — nicht nur das Training.',
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 12),
        ...ActivityLevel.values.map(
          (level) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: level.label,
              subtitle: level.subtitle,
              selected: draft.activityLevel == level,
              onTap: () => controller.setActivityLevel(level),
            ),
          ),
        ),
      ],
    );
  }
}

/// Parses an integer field, trimming whitespace. Returns `null` for empty
/// or unparseable input — never silently keeps whatever the caller had
/// before (CTO finding 2: an invalid/cleared field must produce a real
/// `null`, not a stale valid value).
int? _parseInt(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  return int.tryParse(trimmed);
}

/// Parses a decimal field, accepting either `80.5` or the German `80,5`
/// (this app is tested on a German Android locale). Returns `null` for
/// empty or unparseable input, same "never preserve stale data" rule as
/// [_parseInt]. Backend numeric formats are untouched — normalization
/// happens purely on the Flutter side before `double.tryParse`.
double? _parseGermanDouble(String raw) {
  final normalized = raw.trim().replaceAll(',', '.');
  if (normalized.isEmpty) return null;
  return double.tryParse(normalized);
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.suffix,
    required this.onChanged,
    this.initialValue,
    this.allowDecimal = true,
  });

  final String label;
  final String suffix;
  final String? initialValue;
  final bool allowDecimal;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      initialValue: initialValue,
      onChanged: onChanged,
      keyboardType: TextInputType.numberWithOptions(decimal: allowDecimal),
      inputFormatters: [
        // Allows a German decimal comma alongside a period for height/weight
        // ("80,5" as well as "80.5"); integer-only fields (age) accept
        // digits only. Filtering, not enforcing a single separator — actual
        // parsing (and comma→period normalization) happens in
        // `_parseGermanDouble`/`_parseInt` above.
        FilteringTextInputFormatter.allow(
          allowDecimal ? RegExp(r'^[0-9]*[.,]?[0-9]*$') : RegExp(r'^[0-9]*$'),
        ),
      ],
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: label, suffixText: suffix),
    );
  }
}

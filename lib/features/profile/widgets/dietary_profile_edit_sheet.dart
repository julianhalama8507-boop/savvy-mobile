import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../onboarding/widgets/spring_selection_tile.dart';
import '../models/profile_models.dart';

class DietaryProfileDraft {
  const DietaryProfileDraft({required this.dietaryPreference, required this.restrictions});

  final DietaryPreference dietaryPreference;
  final List<String> restrictions;
}

/// Edit sheet for dietary preference + free-text restriction tags
/// (SPEC-015A). `restrictions` was never collected during onboarding (only
/// ever sent as an empty list there) — this is the first real UI for it,
/// matching `DietaryProfileIn`'s bounds (`_MAX_RESTRICTIONS` / max tag
/// length) loosely on the client; the backend remains authoritative.
Future<DietaryProfileDraft?> showDietaryProfileEditSheet(
  BuildContext context,
  DietaryProfile? current,
) {
  return showModalBottomSheet<DietaryProfileDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _DietaryProfileEditSheet(current: current),
    ),
  );
}

class _DietaryProfileEditSheet extends StatefulWidget {
  const _DietaryProfileEditSheet({required this.current});

  final DietaryProfile? current;

  @override
  State<_DietaryProfileEditSheet> createState() => _DietaryProfileEditSheetState();
}

class _DietaryProfileEditSheetState extends State<_DietaryProfileEditSheet> {
  DietaryPreference? _preference;
  late List<String> _restrictions = List.of(widget.current?.restrictions ?? const []);
  final _restrictionController = TextEditingController();
  String? _error;

  static const _maxRestrictions = 20;
  static const _maxRestrictionLength = 40;

  @override
  void initState() {
    super.initState();
    _preference = widget.current?.dietaryPreference;
  }

  @override
  void dispose() {
    _restrictionController.dispose();
    super.dispose();
  }

  void _addRestriction() {
    final value = _restrictionController.text.trim();
    if (value.isEmpty) return;
    if (value.length > _maxRestrictionLength) {
      setState(() => _error = 'Maximal $_maxRestrictionLength Zeichen pro Eintrag.');
      return;
    }
    if (_restrictions.length >= _maxRestrictions) {
      setState(() => _error = 'Maximal $_maxRestrictions Einträge.');
      return;
    }
    if (_restrictions.contains(value)) {
      _restrictionController.clear();
      return;
    }
    setState(() {
      _restrictions = [..._restrictions, value];
      _restrictionController.clear();
      _error = null;
    });
  }

  void _removeRestriction(String value) {
    setState(() => _restrictions = _restrictions.where((r) => r != value).toList());
  }

  void _submit() {
    final preference = _preference;
    if (preference == null) {
      setState(() => _error = 'Bitte eine Ernährungsweise auswählen.');
      return;
    }
    Navigator.of(context)
        .pop(DietaryProfileDraft(dietaryPreference: preference, restrictions: _restrictions));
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
            Text('Ernährung bearbeiten', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            ...DietaryPreference.values.map(
              (preference) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SpringSelectionTile(
                  label: preference.label,
                  subtitle: preference.subtitle,
                  selected: _preference == preference,
                  onTap: () => setState(() => _preference = preference),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('Unverträglichkeiten / Einschränkungen', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Optional — wird aktuell nicht in Rezeptempfehlungen berücksichtigt.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _restrictionController,
                    decoration: const InputDecoration(hintText: 'z. B. Nüsse, Laktose'),
                    onSubmitted: (_) => _addRestriction(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _addRestriction,
                  icon: const Icon(Icons.add_circle_rounded),
                ),
              ],
            ),
            if (_restrictions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final restriction in _restrictions)
                    Chip(
                      label: Text(restriction),
                      onDeleted: () => _removeRestriction(restriction),
                    ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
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
}

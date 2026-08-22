import 'package:flutter/material.dart';

/// Compact rename dialog for the Profile header (SPEC-015A). Returns the
/// trimmed new name, or `null` if the user cancelled or entered nothing.
/// Persisting is the caller's job — this widget stays a pure form, same
/// convention as `HouseholdScreen._MemberTile._promptName`.
Future<String?> showDisplayNameEditDialog(BuildContext context, String currentName) {
  final controller = TextEditingController(text: currentName);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Name ändern'),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        maxLength: 200,
        decoration: const InputDecoration(labelText: 'Anzeigename'),
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: const Text('Speichern'),
        ),
      ],
    ),
  );
}

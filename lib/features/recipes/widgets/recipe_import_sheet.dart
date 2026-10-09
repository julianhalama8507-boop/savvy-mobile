import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../models/recipe_draft_models.dart';
import '../models/recipe_models.dart';
import '../state/recipes_controller.dart';

/// Opens the "Rezept importieren" sheet: pasted recipe TEXT → AI Gateway
/// draft (`POST /ai/{ws}/recipe-draft/extract`) → an editable
/// "KI-Entwurf – bitte prüfen" → explicit "Rezept speichern", which goes
/// through the EXISTING canonical `createRecipe` path (no parallel
/// persistence model).
///
/// Deliberately text-only: no URL is ever fetched (no scraping, no SSRF).
/// [onManual] lets the caller open the normal manual recipe editor when the
/// user prefers it or the AI import is unavailable.
Future<void> showRecipeImportSheet(
  BuildContext context, {
  VoidCallback? onManual,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => RecipeImportSheet(onManual: onManual),
  );
}

/// Only a bare link (mirrors the backend's rejection) — a URL inside real
/// recipe text is fine.
final RegExp _onlyAUrl = RegExp(
  r'^(?:https?://|www\.)\S+$',
  caseSensitive: false,
);

class RecipeImportSheet extends ConsumerStatefulWidget {
  const RecipeImportSheet({super.key, this.onManual});

  final VoidCallback? onManual;

  @override
  ConsumerState<RecipeImportSheet> createState() => _RecipeImportSheetState();
}

/// One editable ingredient row. Empty quantity/unit controllers mean the
/// pasted text did not state that fact — it stays unknown until the user
/// resolves it.
class _DraftRow {
  _DraftRow({String? name, double? quantity, String? unit})
    : name = TextEditingController(text: name ?? ''),
      quantity = TextEditingController(
        text: quantity == null ? '' : _formatNumber(quantity),
      ),
      unit = TextEditingController(text: unit ?? '');

  final TextEditingController name;
  final TextEditingController quantity;
  final TextEditingController unit;

  void dispose() {
    name.dispose();
    quantity.dispose();
    unit.dispose();
  }
}

String _formatNumber(double value) =>
    value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toString();

double? _parseNumber(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  return double.tryParse(trimmed.replaceAll(',', '.'));
}

class _RecipeImportSheetState extends ConsumerState<RecipeImportSheet> {
  final TextEditingController _text = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _servings = TextEditingController();
  final TextEditingController _kcal = TextEditingController();
  final TextEditingController _protein = TextEditingController();
  final TextEditingController _carbs = TextEditingController();
  final TextEditingController _fat = TextEditingController();
  final List<_DraftRow> _rows = [];

  /// Rows the user removed. Their controllers are still attached to the
  /// mounted fields for the rest of this frame, so they are only disposed
  /// with the sheet.
  final List<_DraftRow> _removedRows = [];

  bool _extracting = false;
  bool _saving = false;
  bool _reviewing = false;
  bool _showMissing = false;
  bool _draftHadNutrition = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    _servings.dispose();
    _kcal.dispose();
    _protein.dispose();
    _carbs.dispose();
    _fat.dispose();
    for (final row in [..._rows, ..._removedRows]) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _extract() async {
    final text = _text.text.trim();
    if (_extracting) return;
    if (text.isEmpty || _onlyAUrl.hasMatch(text)) {
      setState(() => _error = 'Füge den Rezepttext ein.');
      return;
    }
    setState(() {
      _extracting = true;
      _error = null;
    });
    try {
      final draft = await ref
          .read(recipesControllerProvider.notifier)
          .runRecipeDraft(text);
      if (!mounted) return;
      if (draft.isUnavailable) {
        setState(
          () =>
              _error = switch (draft.errorCode) {
                'ai_disabled' =>
                  'Der KI-Import ist serverseitig nicht '
                      'konfiguriert. Dein Text bleibt erhalten – du kannst das '
                      'Rezept stattdessen manuell anlegen.',
                'ai_timeout' =>
                  'Die KI hat nicht rechtzeitig geantwortet. '
                      'Dein Text bleibt erhalten – versuche es erneut oder lege '
                      'das Rezept manuell an.',
                _ =>
                  'Der KI-Import war gerade nicht erreichbar. Dein Text '
                      'bleibt erhalten – versuche es erneut oder lege das '
                      'Rezept manuell an.',
              },
        );
      } else if (!draft.hasDraft) {
        setState(
          () =>
              _error =
                  'Kein Rezept erkannt. Prüfe, ob der Text die Zutaten enthält.',
        );
      } else {
        _loadDraft(draft);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Der Import konnte nicht durchgeführt werden.');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  void _loadDraft(RecipeDraftResult draft) {
    _removedRows.addAll(_rows);
    _rows
      ..clear()
      ..addAll([
        for (final i in draft.ingredients)
          _DraftRow(name: i.displayName, quantity: i.quantity, unit: i.unit),
      ]);
    _name.text = draft.name ?? '';
    // Unknown stays unknown: no servings default.
    _servings.text = draft.servings == null ? '' : '${draft.servings}';
    _draftHadNutrition = draft.hasNutrition;
    _kcal.text = draft.hasNutrition ? _formatNumber(draft.kcal!) : '';
    _protein.text = draft.hasNutrition ? _formatNumber(draft.proteinG!) : '';
    _carbs.text = draft.hasNutrition ? _formatNumber(draft.carbsG!) : '';
    _fat.text = draft.hasNutrition ? _formatNumber(draft.fatG!) : '';
    setState(() {
      _reviewing = true;
      _showMissing = false;
      _error = null;
    });
  }

  void _manual() {
    final onManual = widget.onManual;
    Navigator.of(context).pop();
    onManual?.call();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() {
        _showMissing = true;
        _error = 'Bitte einen Namen eingeben.';
      });
      return;
    }
    final servings = int.tryParse(_servings.text.trim());
    if (servings == null || servings <= 0) {
      setState(() {
        _showMissing = true;
        _error = 'Bitte eine positive Anzahl Portionen angeben.';
      });
      return;
    }

    final ingredients = <RecipeIngredientDraft>[];
    for (final row in _rows) {
      final displayName = row.name.text.trim();
      if (displayName.isEmpty) continue;
      final quantity = _parseNumber(row.quantity.text);
      final unit = row.unit.text.trim();
      if (quantity == null || quantity <= 0 || unit.isEmpty) {
        setState(() {
          _showMissing = true;
          _error =
              'Menge und Einheit für "$displayName" fehlen oder sind '
              'ungültig – im Text nicht angegeben? Bitte ergänzen oder die '
              'Zutat entfernen.';
        });
        return;
      }
      ingredients.add(
        RecipeIngredientDraft(
          displayName: displayName,
          quantity: quantity,
          unit: unit,
        ),
      );
    }
    if (ingredients.isEmpty) {
      setState(() {
        _showMissing = true;
        _error = 'Bitte mindestens eine Zutat angeben.';
      });
      return;
    }

    final nutritionTexts = [
      _kcal.text.trim(),
      _protein.text.trim(),
      _carbs.text.trim(),
      _fat.text.trim(),
    ];
    RecipeNutritionDraft? nutrition;
    if (nutritionTexts.any((t) => t.isNotEmpty)) {
      final values = nutritionTexts.map(_parseNumber).toList();
      if (values.any((v) => v == null || v < 0)) {
        setState(
          () =>
              _error =
                  'Bitte alle vier Nährwertfelder mit gültigen '
                  'Zahlen ausfüllen oder alle leer lassen.',
        );
        return;
      }
      nutrition = RecipeNutritionDraft(
        kcal: values[0]!,
        proteinG: values[1]!,
        carbsG: values[2]!,
        fatG: values[3]!,
      );
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // The EXISTING canonical persistence path — an import creates a
      // normal Recipe, nothing else.
      await ref
          .read(recipesControllerProvider.notifier)
          .createRecipe(name, servings, ingredients, nutrition: nutrition);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Rezept "$name" gespeichert.')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Das Rezept konnte nicht gespeichert werden.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: Spacing.lg,
        right: Spacing.lg,
        top: Spacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + Spacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Rezept importieren',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: Spacing.xs),
            if (_reviewing)
              ..._reviewChildren(context)
            else
              ..._inputChildren(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _inputChildren(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Text(
        'Füge den Text eines Rezepts ein – aus Notizen, WhatsApp, '
        'Instagram oder einer Webseite. Du prüfst und bestätigst, bevor '
        'etwas gespeichert wird.',
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      ),
      const SizedBox(height: Spacing.md),
      TextField(
        key: const ValueKey('recipe-import-text'),
        controller: _text,
        minLines: 6,
        maxLines: 10,
        maxLength: 8000,
        keyboardType: TextInputType.multiline,
        decoration: const InputDecoration(
          hintText: 'Rezepttext hier einfügen …',
          helperText:
              'Links werden nicht abgerufen – füge den Rezepttext selbst ein.',
        ),
      ),
      const SizedBox(height: Spacing.sm),
      FilledButton.icon(
        key: const ValueKey('recipe-import-extract'),
        onPressed: _extracting ? null : _extract,
        icon:
            _extracting
                ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
                : const Icon(Icons.auto_awesome_rounded),
        label: Text(_extracting ? 'Analysiere Rezept …' : 'Entwurf erstellen'),
      ),
      if (_error != null) ...[
        const SizedBox(height: Spacing.sm),
        Text(
          _error!,
          key: const ValueKey('recipe-import-error'),
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
        ),
      ],
      const SizedBox(height: Spacing.xs),
      TextButton(
        key: const ValueKey('recipe-import-manual'),
        onPressed: _manual,
        child: const Text('Lieber manuell anlegen'),
      ),
    ];
  }

  List<Widget> _reviewChildren(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Row(
        children: [
          Icon(
            Icons.auto_awesome_rounded,
            size: 14,
            color: AppColors.secondaryAccent,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'KI-ENTWURF – BITTE PRÜFEN',
              key: const ValueKey('recipe-import-draft-label'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.secondaryAccent,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: Spacing.xs),
      Text(
        'Nur was im Text stand, wurde übernommen. Fehlende Angaben sind '
        'leer – bitte ergänzen. Gespeichert wird erst mit „Rezept '
        'speichern“.',
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      ),
      const SizedBox(height: Spacing.md),
      TextField(
        key: const ValueKey('recipe-import-name'),
        controller: _name,
        decoration: InputDecoration(
          labelText: 'Name',
          errorText: _showMissing && _name.text.trim().isEmpty ? 'Fehlt' : null,
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: Spacing.md),
      TextField(
        key: const ValueKey('recipe-import-servings'),
        controller: _servings,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: 'Portionen',
          helperText: 'Wie viele Portionen ergibt dieses Rezept?',
          hintText: 'Nicht im Text – bitte eintragen',
          errorText:
              _showMissing && (int.tryParse(_servings.text.trim()) ?? 0) <= 0
                  ? 'Fehlt'
                  : null,
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: Spacing.md),
      Text(
        'Zutaten (für das komplette Rezept)',
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: Spacing.sm),
      for (var i = 0; i < _rows.length; i++) _ingredientRow(i),
      TextButton.icon(
        key: const ValueKey('recipe-import-add-row'),
        onPressed: () => setState(() => _rows.add(_DraftRow())),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Zutat hinzufügen'),
      ),
      const SizedBox(height: Spacing.md),
      Text(
        'Nährwerte pro Portion (optional)',
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: Spacing.xs),
      Text(
        _draftHadNutrition
            ? 'Aus dem Text übernommen (pro Portion) – bitte prüfen.'
            : 'Im Text nicht angegeben. Alle vier Felder zusammen ausfüllen, '
                'oder leer lassen.',
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      ),
      const SizedBox(height: Spacing.sm),
      Row(
        children: [
          Expanded(child: _nutritionField(_kcal, 'kcal')),
          const SizedBox(width: Spacing.sm),
          Expanded(child: _nutritionField(_protein, 'Protein g')),
        ],
      ),
      const SizedBox(height: Spacing.sm),
      Row(
        children: [
          Expanded(child: _nutritionField(_carbs, 'Carbs g')),
          const SizedBox(width: Spacing.sm),
          Expanded(child: _nutritionField(_fat, 'Fett g')),
        ],
      ),
      if (_error != null) ...[
        const SizedBox(height: Spacing.md),
        Text(
          _error!,
          key: const ValueKey('recipe-import-error'),
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
        ),
      ],
      const SizedBox(height: Spacing.lg),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          key: const ValueKey('recipe-import-save'),
          onPressed: _saving ? null : _save,
          child:
              _saving
                  ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                  : const Text('Rezept speichern'),
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          TextButton(
            key: const ValueKey('recipe-import-back'),
            onPressed:
                _saving
                    ? null
                    : () => setState(() {
                      _reviewing = false;
                      _error = null;
                    }),
            child: const Text('Zurück zum Text'),
          ),
          TextButton(
            key: const ValueKey('recipe-import-discard'),
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Verwerfen'),
          ),
        ],
      ),
    ];
  }

  Widget _nutritionField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
    );
  }

  Widget _ingredientRow(int index) {
    final row = _rows[index];
    final missingQuantity = (_parseNumber(row.quantity.text) ?? 0) <= 0;
    final missingUnit = row.unit.text.trim().isEmpty;
    final named = row.name.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: row.name,
              decoration: const InputDecoration(labelText: 'Zutat'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 2,
            child: TextField(
              controller: row.quantity,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Menge',
                hintText: 'fehlt',
                errorText:
                    _showMissing && named && missingQuantity ? 'Fehlt' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 2,
            child: TextField(
              controller: row.unit,
              decoration: InputDecoration(
                labelText: 'Einheit',
                hintText: 'fehlt',
                errorText:
                    _showMissing && named && missingUnit ? 'Fehlt' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          IconButton(
            tooltip: 'Zutat entfernen',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed:
                () => setState(() {
                  _removedRows.add(_rows.removeAt(index));
                }),
          ),
        ],
      ),
    );
  }
}

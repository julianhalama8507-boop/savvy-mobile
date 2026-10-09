import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../voice/widgets/voice_capture_panel.dart';
import '../models/inventory_models.dart';
import '../state/inventory_controller.dart';

/// Opens the Kitchen Audit modal bottom sheet: a free-text description of
/// groceries the user already has, turned into candidate rows via
/// `POST /ai/{ws}/kitchen-audit/extract`.
///
/// POL-57 pre-beta pass: extraction alone is no longer the end of this
/// flow — see [_ResultCard]/[_CandidateEditRow] below for the review +
/// confirm step that actually persists to Inventory.
///
/// [onItemsSaved] fires with the number of items a confirm actually
/// persisted (used by onboarding's Inventory Genesis to count real items).
Future<void> showKitchenAuditSheet(
  BuildContext context, {
  ValueChanged<int>? onItemsSaved,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => KitchenAuditSheet(onItemsSaved: onItemsSaved),
  );
}

/// One row's editable, user-reviewed state — starts from EXACTLY what the AI
/// candidate honestly knew. A quantity/unit the candidate did not state
/// starts EMPTY ("Menge fehlt"), never a guessed `1` / `Stk`: unknown stays
/// unknown, and the user must either enter a real amount + unit or
/// deselect the row before it can be persisted (see
/// [InventoryController.confirmKitchenAuditCandidates], which needs a real
/// quantity for the canonical Inventory row).
class _EditableRow {
  _EditableRow(KitchenAuditCandidate candidate)
      : itemName = candidate.itemName,
        included = true,
        nameController = TextEditingController(text: candidate.itemName),
        amountController = TextEditingController(
          text: candidate.quantity == null
              ? ''
              : _formatQuantity(candidate.quantity!),
        ),
        unitController = TextEditingController(text: candidate.unit ?? '');

  String itemName;
  bool included;

  /// Set once the user tried to confirm with this row still incomplete, so
  /// inline errors appear only after an attempt (not on first render).
  bool showErrors = false;
  final TextEditingController nameController;
  final TextEditingController amountController;
  final TextEditingController unitController;

  double? get parsedAmount =>
      double.tryParse(amountController.text.trim().replaceAll(',', '.'));

  bool get amountMissing => amountController.text.trim().isEmpty;
  bool get amountInvalid =>
      !amountMissing && ((parsedAmount ?? 0) <= 0);
  bool get unitMissing => unitController.text.trim().isEmpty;

  /// A selected row can be persisted only with a real, positive amount, a
  /// unit and a name.
  bool get isComplete =>
      nameController.text.trim().isNotEmpty &&
      (parsedAmount ?? 0) > 0 &&
      !unitMissing;

  static String _formatQuantity(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  void dispose() {
    nameController.dispose();
    amountController.dispose();
    unitController.dispose();
  }
}

/// Kitchen Audit — describes existing groceries by voice ([VoiceCapturePanel]
/// transcribes into the same text field) or free text, reviews what
/// Savvy's AI Gateway recognized as editable candidate rows, and persists
/// only what the user explicitly confirms.
class KitchenAuditSheet extends ConsumerStatefulWidget {
  const KitchenAuditSheet({super.key, this.onItemsSaved});

  final ValueChanged<int>? onItemsSaved;

  @override
  ConsumerState<KitchenAuditSheet> createState() => _KitchenAuditSheetState();
}

class _KitchenAuditSheetState extends ConsumerState<KitchenAuditSheet> {
  final TextEditingController _input = TextEditingController();
  bool _sending = false;
  bool _confirming = false;
  KitchenAuditExtractionResult? _result;
  List<_EditableRow>? _rows;
  String? _error;
  KitchenAuditConfirmResult? _confirmResult;

  @override
  void dispose() {
    _input.dispose();
    for (final row in _rows ?? const <_EditableRow>[]) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final transcript = _input.text.trim();
    if (transcript.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
      _confirmResult = null;
    });
    try {
      final result = await ref
          .read(inventoryControllerProvider.notifier)
          .runAudit(transcript);
      if (!mounted) return;
      for (final row in _rows ?? const <_EditableRow>[]) {
        row.dispose();
      }
      setState(() {
        _result = result;
        _rows = result.items.map((c) => _EditableRow(c)).toList();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Erkennung konnte nicht durchgeführt werden.';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _confirm() async {
    final rows = _rows;
    if (rows == null || _confirming) return;
    final selected = rows.where((r) => r.included).toList();
    if (selected.isEmpty) return;

    // Review boundary: nothing is persisted while ANY selected row is
    // incomplete. Incomplete rows get inline errors; the user enters a real
    // amount + unit or deselects the row. Nothing is auto-filled or dropped.
    final incomplete = selected.where((r) => !r.isComplete).toList();
    if (incomplete.isNotEmpty) {
      setState(() {
        for (final row in incomplete) {
          row.showErrors = true;
        }
        _error = 'Bitte Menge und Einheit ergänzen oder den Artikel abwählen.';
      });
      return;
    }

    final items = <ConfirmedKitchenAuditItem>[
      for (final row in selected)
        ConfirmedKitchenAuditItem(
          itemName: row.nameController.text.trim(),
          amount: row.parsedAmount!,
          unit: row.unitController.text.trim(),
        ),
    ];

    setState(() {
      _confirming = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(inventoryControllerProvider.notifier)
          .confirmKitchenAuditCandidates(items);
      if (result.succeededCount > 0) {
        widget.onItemsSaved?.call(result.succeededCount);
      }
      if (!mounted) return;
      setState(() {
        _confirmResult = result;
        // Only the successfully-persisted rows disappear from review — a
        // partial failure keeps the failed ones visible/editable so the
        // user can retry, never silently presented as saved.
        if (result.allSucceeded) {
          for (final row in _rows ?? const <_EditableRow>[]) {
            row.dispose();
          }
          _result = null;
          _rows = null;
          _input.clear();
        } else {
          _rows = rows
              .where((r) => !r.included || result.failedItemNames.contains(r.itemName))
              .toList();
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Bestand konnte nicht gespeichert werden.';
      });
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final rows = _rows;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome_rounded,
                    color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Bestand erkennen',
                        style: theme.textTheme.titleLarge),
                    Text(
                      'Beschreibe, was du zu Hause hast. Du prüfst und '
                      'bestätigst, bevor etwas gespeichert wird.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          VoiceCapturePanel(
            idleLabel: 'Sprich deinen Bestand ein',
            enabled: !_sending && !_confirming,
            onTranscript: (transcript) {
              _input.text = transcript;
              _submit();
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _input,
            minLines: 2,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: '… oder tippe: „500 g Nudeln, 2 Eier, etwas Milch“',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _sending ? null : _submit,
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(_sending ? 'Wird analysiert …' : 'Bestand analysieren'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.error),
            ),
          ],
          if (_confirmResult != null && _confirmResult!.allSucceeded) ...[
            const SizedBox(height: 12),
            Text(
              '${_confirmResult!.succeededCount} Artikel gespeichert.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.success),
            ),
          ],
          if (_result != null && rows != null) ...[
            const SizedBox(height: 16),
            _ResultCard(result: _result!, rows: rows),
            if (rows.isNotEmpty) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: (_confirming || !rows.any((r) => r.included))
                    ? null
                    : _confirm,
                child: _confirming
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Alles übernehmen'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Renders one completed extraction: provider/degradation context, and
/// one editable [_CandidateEditRow] per candidate.
class _ResultCard extends StatefulWidget {
  const _ResultCard({required this.result, required this.rows});

  final KitchenAuditExtractionResult result;
  final List<_EditableRow> rows;

  @override
  State<_ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends State<_ResultCard> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = widget.result;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                result.isAi
                    ? Icons.auto_awesome_rounded
                    : Icons.functions_rounded,
                size: 14,
                color: result.isAi
                    ? AppColors.secondaryAccent
                    : AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  result.isAi
                      ? 'AI GATEWAY · ${(result.model ?? '').toUpperCase()}'
                      : 'SAVVY ENGINE (KONSERVATIV)',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: result.isAi
                        ? AppColors.secondaryAccent
                        : AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Provider/degradation truth, preserved exactly (SPEC-021A):
          // "local, not degraded" means no remote provider was configured
          // at all — this must never read as high-confidence AI output.
          if (result.gatewayDisabled) ...[
            Text(
              'Die KI ist serverseitig nicht konfiguriert – POLAWARE zeigt '
              'die konservative, lokale Erkennung.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ] else if (result.degraded) ...[
            Text(
              'Der KI-Dienst war gerade nicht erreichbar '
              '(${result.errorCode ?? 'unbekannt'}) – POLAWARE zeigt die '
              'konservative, lokale Erkennung.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.warning),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            'Prüfe Menge/Einheit, wähle ab, was nicht stimmt.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 12),
          if (widget.rows.isEmpty)
            _EmptyResult(theme: theme)
          else
            for (final row in widget.rows)
              _CandidateEditRow(
                key: ObjectKey(row),
                row: row,
                onChanged: () => setState(() {}),
              ),
        ],
      ),
    );
  }
}

class _EmptyResult extends StatelessWidget {
  const _EmptyResult({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Keine sicheren Lebensmittel erkannt.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Versuche es mit konkreteren Mengen und Namen, z. B. '
          '„500 g Nudeln“.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

/// One editable, includable candidate row. Storage location and price are
/// deliberately absent from this row entirely — the AI candidate never
/// determines them, and this flow never invents them (see
/// [InventoryRepository.addItem]'s doc comment); they simply stay unknown
/// on the persisted item, exactly like any other genuinely-unknown fact.
class _CandidateEditRow extends StatelessWidget {
  const _CandidateEditRow({super.key, required this.row, required this.onChanged});

  final _EditableRow row;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Checkbox(
            value: row.included,
            onChanged: (v) {
              row.included = v ?? false;
              onChanged();
            },
          ),
          Expanded(
            flex: 3,
            child: TextField(
              controller: row.nameController,
              enabled: row.included,
              style: theme.textTheme.bodyMedium,
              decoration: const InputDecoration(isDense: true, hintText: 'Artikel'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: row.amountController,
              enabled: row.included,
              onChanged: (_) => onChanged(),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                // A missing amount is shown as such — never a guessed value.
                hintText: 'Menge fehlt',
                hintStyle: row.included && row.amountMissing
                    ? const TextStyle(color: AppColors.warning)
                    : null,
                errorText: row.included && row.showErrors
                    ? (row.amountMissing
                        ? 'Menge fehlt'
                        : (row.amountInvalid ? 'Ungültig' : null))
                    : null,
                errorStyle: const TextStyle(fontSize: 10),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: row.unitController,
              enabled: row.included,
              onChanged: (_) => onChanged(),
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Einheit',
                errorText: row.included && row.showErrors && row.unitMissing
                    ? 'Einheit fehlt'
                    : null,
                errorStyle: const TextStyle(fontSize: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

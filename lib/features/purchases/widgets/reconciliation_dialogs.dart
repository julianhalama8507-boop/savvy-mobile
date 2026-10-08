import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/purchase_draft.dart';

/// Build 3 closure - the two questions the receipt review asks when the backend
/// cannot tell on its own whether (or how) a receipt belongs to a purchase
/// that already exists. One real shopping trip is ONE purchase: instead of
/// guessing, the user decides. Nothing has been written when these appear.

const List<String> _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

/// "Fr 9.10., 14:32" in the device's local time.
String formatPurchaseMoment(DateTime moment) {
  final local = moment.toLocal();
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  return '${_weekdays[local.weekday - 1]} ${local.day}.${local.month}., $time';
}

String _amount(double value) {
  final text =
      value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return text.replaceAll('.', ',');
}

/// The user's answer to "which purchase?".
class PurchaseChoiceAnswer {
  /// The chosen existing purchase, or `null` for "a new purchase".
  const PurchaseChoiceAnswer(this.purchaseId);
  final String? purchaseId;
}

/// Asks which existing purchase the receipt belongs to. Returns `null` when
/// the user closes the dialog without answering (then nothing is confirmed).
Future<PurchaseChoiceAnswer?> showPurchaseChoiceDialog(
  BuildContext context,
  PurchaseChoiceQuestion question,
) {
  return showDialog<PurchaseChoiceAnswer>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      // Only someone else's trip matches: the user cannot attach the receipt
      // to it, so the text must not promise that they can.
      final onlyOthers = question.candidates.every((c) => c.otherMember);
      return AlertDialog(
        key: const Key('reconciliation-choice-dialog'),
        title: const Text('Gehört dieser Bon zu einem Einkauf?'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  onlyOthers
                      ? 'Ein anderes Haushaltsmitglied hat vor Kurzem einen '
                          'passenden Einkauf abgeschlossen. Gehört der Bon dazu, '
                          'sollte diese Person ihn scannen – sonst landen die '
                          'Artikel doppelt im Vorrat.'
                      : 'Du hast vor Kurzem einen Einkauf abgeschlossen. Wenn '
                          'der Bon dazu gehört, wird nichts doppelt gebucht – er '
                          'ergänzt nur Preise und Details.',
                  key: const Key('reconciliation-choice-intro'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                for (final candidate in question.candidates)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      key: Key('reconciliation-candidate-${candidate.purchaseId}'),
                      enabled: candidate.selectable,
                      leading: const Icon(Icons.shopping_bag_outlined),
                      title: Text(
                        'Einkauf ${formatPurchaseMoment(candidate.occurredAt)}',
                      ),
                      subtitle: Text(
                        candidate.otherMember
                            ? 'Von einem anderen Haushaltsmitglied '
                                'abgeschlossen – nur diese Person kann den Bon '
                                'zuordnen.'
                            : candidate.alreadyReconciled
                            ? 'Hat bereits einen Kassenbon.'
                            : candidate.itemNames.isEmpty
                            ? '${candidate.lineCount} Artikel'
                            : candidate.itemNames.join(', '),
                        maxLines: candidate.otherMember ? 4 : 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap:
                          candidate.selectable
                              ? () => Navigator.of(context).pop(
                                PurchaseChoiceAnswer(candidate.purchaseId),
                              )
                              : null,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton.tonal(
            key: const Key('reconciliation-new-purchase'),
            onPressed:
                () => Navigator.of(context).pop(const PurchaseChoiceAnswer(null)),
            child: const Text('Neuer Einkauf'),
          ),
        ],
      );
    },
  );
}

/// Asks, for every receipt line the backend could not place, which line of the
/// purchase it is - or whether it was bought in addition. Returns
/// `{receipt line index: purchase line id | null (= in addition)}`, or `null`
/// when the user closes the dialog without answering.
Future<Map<int, String?>?> showLineMappingDialog(
  BuildContext context,
  LineMappingQuestion question,
) {
  return showDialog<Map<int, String?>>(
    context: context,
    builder: (_) => _LineMappingDialog(question: question),
  );
}

/// Sentinel dropdown value for "bought in addition" (a purchase line id is a
/// UUID, so it can never collide).
const String _inAddition = '__in_addition__';

class _LineMappingDialog extends StatefulWidget {
  const _LineMappingDialog({required this.question});

  final LineMappingQuestion question;

  @override
  State<_LineMappingDialog> createState() => _LineMappingDialogState();
}

class _LineMappingDialogState extends State<_LineMappingDialog> {
  /// receipt line index -> chosen dropdown value. A related line the backend
  /// SUGGESTED starts preselected (visibly); everything else starts open, so
  /// nothing is decided by a careless tap on the confirm button.
  late final Map<int, String?> _choice = {
    for (final line in widget.question.unresolved)
      line.index: line.suggestedPurchaseLineId,
  };

  bool get _complete => _choice.values.every((value) => value != null);

  bool _takenElsewhere(String purchaseLineId, int index) => _choice.entries.any(
    (entry) => entry.key != index && entry.value == purchaseLineId,
  );

  void _submit() {
    Navigator.of(context).pop({
      for (final entry in _choice.entries)
        entry.key: entry.value == _inAddition ? null : entry.value,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = widget.question;
    return AlertDialog(
      key: const Key('reconciliation-lines-dialog'),
      title: const Text('Was davon stand auf deiner Liste?'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Diese Artikel vom Bon konnte ich deinem Einkauf nicht sicher '
                'zuordnen. Ordne sie zu, damit nichts doppelt im Vorrat landet.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              for (final line in question.unresolved) ...[
                Text(
                  '${line.itemName} · ${_amount(line.amount)} ${line.unit}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                DropdownButton<String>(
                  key: Key('reconciliation-line-${line.index}'),
                  isExpanded: true,
                  value: _choice[line.index],
                  hint: const Text('Bitte wählen'),
                  items: [
                    for (final open in question.openLines)
                      if (!_takenElsewhere(open.purchaseLineId, line.index))
                        DropdownMenuItem(
                          value: open.purchaseLineId,
                          child: Text(
                            'ist „${open.itemName}“ '
                            '(${_amount(open.amount)} ${open.unit})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    const DropdownMenuItem(
                      value: _inAddition,
                      child: Text('zusätzlich gekauft'),
                    ),
                  ],
                  onChanged:
                      (value) => setState(() => _choice[line.index] = value),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          key: const Key('reconciliation-lines-confirm'),
          onPressed: _complete ? _submit : null,
          child: const Text('Zuordnen'),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../models/inventory_models.dart';
import '../state/inventory_controller.dart';

/// Opens the Kitchen Audit modal bottom sheet (SPEC-021A): a free-text
/// description of groceries the user already has, turned into READ-ONLY
/// candidate rows via `POST /ai/{ws}/kitchen-audit/extract`. Nothing here
/// ever writes to Inventory.
Future<void> showKitchenAuditSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const KitchenAuditSheet(),
  );
}

/// Kitchen Audit — describes existing groceries in free text (voice
/// transcription plugs into the same text field later) and shows what
/// Savvy's AI Gateway recognized, as read-only candidates.
///
/// SPEC-021A: this is extraction, not recipe generation, and never
/// persists Inventory on its own — there is deliberately no save/confirm/
/// add-to-Inventory action anywhere in this sheet.
class KitchenAuditSheet extends ConsumerStatefulWidget {
  const KitchenAuditSheet({super.key});

  @override
  ConsumerState<KitchenAuditSheet> createState() => _KitchenAuditSheetState();
}

class _KitchenAuditSheetState extends ConsumerState<KitchenAuditSheet> {
  final TextEditingController _input = TextEditingController();
  bool _sending = false;
  KitchenAuditExtractionResult? _result;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final transcript = _input.text.trim();
    if (transcript.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(inventoryControllerProvider.notifier)
          .runAudit(transcript);
      if (!mounted) return;
      setState(() => _result = result);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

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
                      'Beschreibe, was du zu Hause hast. POLAWARE erkennt '
                      'daraus Vorschläge – gespeichert wird noch nichts.',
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
            controller: _input,
            minLines: 2,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: '„500 g Nudeln, 2 Eier, etwas Milch“',
              prefixIcon: Icon(Icons.mic_none_rounded,
                  color: AppColors.textMuted),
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
          if (_result != null) ...[
            const SizedBox(height: 16),
            _ResultCard(result: _result!),
          ],
        ],
      ),
    );
  }
}

/// Renders one completed extraction: provider/degradation context, the
/// read-only candidate list (or a calm empty state), and the mandatory
/// "not saved" notice. No candidate row here is ever editable, and there
/// is no save/confirm/add-to-Inventory action anywhere in this widget.
class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result});

  final KitchenAuditExtractionResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            'Nur Vorschläge – noch nicht gespeichert.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 12),
          if (result.items.isEmpty)
            _EmptyResult(theme: theme)
          else
            ...result.items.map((c) => _CandidateRow(candidate: c)),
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

/// One read-only candidate row. Every field renders its true state —
/// unknown quantity/unit/ownership is labeled as such, never rendered as
/// an invented "1 Stk" or "Haushalt".
class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.candidate});

  final KitchenAuditCandidate candidate;

  String get _quantityLabel {
    final quantity = candidate.quantity;
    final unit = candidate.unit;
    if (quantity == null && unit == null) return 'Menge nicht sicher erkannt';
    if (quantity != null && unit == null) {
      return 'Menge: ${_formatQuantity(quantity)} · Einheit offen';
    }
    if (quantity == null && unit != null) {
      return 'Menge offen · Einheit: $unit';
    }
    return 'Menge: ${_formatQuantity(quantity!)} $unit';
  }

  String get _ownershipLabel => switch (candidate.ownershipHint) {
        KitchenAuditOwnershipHint.household => 'Haushalt',
        KitchenAuditOwnershipHint.private => 'Privat',
        null => 'Zuordnung offen',
      };

  static String _formatQuantity(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: Icon(Icons.circle, size: 6, color: AppColors.textMuted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(candidate.itemName, style: theme.textTheme.bodyMedium),
                Text(
                  '$_quantityLabel · $_ownershipLabel',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

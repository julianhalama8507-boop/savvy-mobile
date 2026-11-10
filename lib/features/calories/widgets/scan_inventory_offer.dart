import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../../kitchen/data/scan_inventory_repository.dart';
import '../../kitchen/models/inventory_models.dart';

/// FPD-01 rule 2 - after a consumption was logged: "Ist das aus deinem Vorrat?".
///
/// OPTIONAL and quiet: nothing is shown when no plausible stock row exists (or
/// the lookup fails). Nothing is deducted unless the person taps a row, and only
/// the amount just consumed (capped at what is in stock - shown, not hidden) is
/// taken from exactly that row. Only mass units (g / kg) are offered: ml or
/// pieces can never be matched to grams without guessing.
Future<void> offerInventoryDeduction(
  BuildContext context,
  WidgetRef ref, {
  required String? barcode,
  required String? productName,
  required double consumedGrams,
}) async {
  List<InventoryMatchCandidate> candidates;
  try {
    candidates = await ref
        .read(scanInventoryRepositoryProvider)
        .matchScannedProduct(
          ref.read(activeWorkspaceIdProvider),
          barcode: barcode,
          name: productName,
        );
  } catch (_) {
    return; // the question is optional; a failed lookup never blocks the log
  }
  final offerable =
      candidates.where((c) => c.amountInGrams != null && c.amountInGrams! > 0).toList();
  if (offerable.isEmpty || !context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (_) => _OfferDialog(candidates: offerable, consumedGrams: consumedGrams),
  );
}

class _OfferDialog extends ConsumerStatefulWidget {
  const _OfferDialog({required this.candidates, required this.consumedGrams});

  final List<InventoryMatchCandidate> candidates;
  final double consumedGrams;

  @override
  ConsumerState<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends ConsumerState<_OfferDialog> {
  // One key for this question; a retry of the same row reuses it, so a double
  // tap or a lost response deducts once. Another row gets its own key.
  final Map<int, String> _keys = {};
  bool _busy = false;
  String? _error;

  String _fmt(double v) =>
      v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

  Future<void> _deduct(InventoryMatchCandidate c) async {
    if (_busy) return;
    final inStock = c.amountInGrams!;
    final grams = widget.consumedGrams < inStock ? widget.consumedGrams : inStock;
    final amount = c.gramsToUnit(grams)!;
    final key = _keys.putIfAbsent(c.itemId, generateIdempotencyKey);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(scanInventoryRepositoryProvider).consumeConfirmed(
            ref.read(activeWorkspaceIdProvider),
            c.itemId,
            amount,
            idempotencyKey: key,
          );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Der Vorrat konnte nicht angepasst werden. Dein Eintrag '
              'in der Ernährung bleibt bestehen.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('inventory-offer'),
      title: const Text('Ist das aus deinem Vorrat?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nur wenn du auswählst, wird die gegessene Menge aus dem Vorrat '
            'abgezogen. Sonst bleibt der Vorrat unverändert.',
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: Spacing.md),
          for (final c in widget.candidates)
            ListTile(
              key: Key('offer-${c.itemId}'),
              contentPadding: EdgeInsets.zero,
              title: Text(c.itemName),
              subtitle: Text(
                '${_fmt(c.amount)} ${c.unit} im Vorrat · '
                '${c.strong ? 'schon einmal mit diesem Barcode gekauft' : 'gleicher Produktname'}'
                '${(c.amountInGrams! < widget.consumedGrams) ? ' · es werden nur ${_fmt(c.amountInGrams!)} g abgezogen' : ' · ${_fmt(widget.consumedGrams)} g werden abgezogen'}',
              ),
              trailing: const Icon(Icons.remove_circle_outline_rounded),
              onTap: _busy ? null : () => _deduct(c),
            ),
          if (_error != null) ...[
            const SizedBox(height: Spacing.sm),
            Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('offer-decline'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Nein, nicht aus dem Vorrat'),
        ),
      ],
    );
  }
}

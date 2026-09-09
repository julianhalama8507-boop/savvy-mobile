import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';

/// SPEC-017C: the reusable, presentation-only minimum-stock editor —
/// extracted from the SPEC-017B `ShoppingItemEditSheet` so that sheet and
/// `ReserveProfilesScreen` share exactly one implementation of the
/// quantity field, validation, and copy (no second, divergent copy).
///
/// Deliberately knows nothing about `ShoppingItem`, `ReserveProfile`, the
/// repository, HTTP, or `workspace_id` — the caller owns the actual
/// mutation and passes `saving`/`removing` back in while it is in flight.
class ReserveProfileSection extends StatefulWidget {
  const ReserveProfileSection({
    super.key,
    required this.unit,
    required this.currentTarget,
    required this.saving,
    required this.removing,
    required this.onSave,
    this.onRemove,
  });

  /// Canonical display unit — e.g. "g", "ml", "Stk". Never converted.
  final String unit;

  /// The currently configured target, if any — null shows the neutral
  /// "no minimum stock set yet" copy instead of a target amount.
  final double? currentTarget;

  final bool saving;
  final bool removing;

  /// Called with the parsed, already-validated (> 0) amount.
  final ValueChanged<double> onSave;

  /// Null hides the "Mindestbestand entfernen" action entirely — mirrors
  /// SPEC-017B: only shown once a profile actually exists.
  final VoidCallback? onRemove;

  @override
  State<ReserveProfileSection> createState() => _ReserveProfileSectionState();
}

class _ReserveProfileSectionState extends State<ReserveProfileSection> {
  late final TextEditingController _amount = TextEditingController(
    text: widget.currentTarget == null ? '' : _trim(widget.currentTarget!),
  );
  String? _localError;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _handleSave() {
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    if (amount == null || amount <= 0) {
      setState(() => _localError = 'Mindestbestand muss größer als 0 sein.');
      return;
    }
    setState(() => _localError = null);
    widget.onSave(amount);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = widget.saving || widget.removing;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Mindestbestand', style: theme.textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(
            widget.currentTarget == null
                ? 'POLAWARE kauft standardmäßig nur, was für Pläne fehlt.'
                : 'Du möchtest ${_trim(widget.currentTarget!)} '
                    '${widget.unit} zusätzlich zuhause haben.',
            style:
                theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Menge (${widget.unit})',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: busy ? null : _handleSave,
                child: const Text('Speichern'),
              ),
            ],
          ),
          if (_localError != null) ...[
            const SizedBox(height: 6),
            Text(_localError!,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.error)),
          ],
          if (widget.onRemove != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: busy ? null : widget.onRemove,
                child: const Text('Mindestbestand entfernen'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}

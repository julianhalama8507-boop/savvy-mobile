import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../../core/widgets/barcode_scanner_view.dart';
import '../../auth/state/session_controller.dart';
import '../../integrations/data/integrations_repository.dart';
import '../../integrations/models/integration_models.dart';
import '../state/shopping_controller.dart';

/// SPEC-018A: Real Barcode Shopping Capture — replaces the SPEC-003
/// placeholder (`scan_placeholder_sheet.dart`'s `ScanMode.barcode` branch).
///
/// Boundary, mirrored from the proven Calories scan flow
/// (`calories/widgets/scan_log_sheet.dart`) but never sharing its business
/// logic — Shopping has no nutrition concept and this command purchases
/// straight into Inventory, it does not log a food entry:
///
///   camera scan -> backend product lookup (UX assistance only)
///   -> user explicitly confirms name/quantity/unit/TOTAL price
///   -> ONE atomic `POST /shopping/{ws}/barcode-purchase`
///
/// The backend never re-resolves the barcode against OpenFoodFacts for the
/// purchase itself (see `ShoppingRepository.barcodePurchase`'s docstring) —
/// a provider outage degrades this screen to manual entry, never blocks a
/// confirmed purchase.
///
/// SPEC-024: no longer wired to any UI entry point — Shopping's overflow
/// menu now opens `purchases/widgets/purchase_capture_screen.dart`'s
/// unified Capture Purchase flow instead, whose own barcode input method
/// goes through the canonical `POST /purchases/{workspace_id}` command
/// rather than `POST /shopping/{ws}/barcode-purchase`. This sheet (and the
/// backend endpoint it calls, and `ShoppingController.purchaseByBarcode`)
/// is left in place, still covered by `test/barcode_purchase_flow_test.dart`,
/// rather than deleted — no known external caller of the endpoint has been
/// ruled out, so removing it is deferred to a dedicated later cleanup SPEC.
Future<void> showBarcodePurchaseSheet(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _BarcodePurchaseFlow()),
  );
}

enum _Stage { scanning, lookingUp, confirming, notFound, providerError }

const List<String> _units = ['Stk', 'g', 'kg', 'ml', 'l', 'Pkg'];

class _BarcodePurchaseFlow extends ConsumerStatefulWidget {
  const _BarcodePurchaseFlow();

  @override
  ConsumerState<_BarcodePurchaseFlow> createState() => _BarcodePurchaseFlowState();
}

class _BarcodePurchaseFlowState extends ConsumerState<_BarcodePurchaseFlow> {
  _Stage _stage = _Stage.scanning;
  String? _lookupError;
  String? _barcode;

  final _name = TextEditingController();
  final _amount = TextEditingController(text: '1');
  String _unit = 'Stk';
  final _price = TextEditingController();
  String? _brand;
  String? _formError;
  bool _submitting = false;

  /// SPEC-018A: ONE idempotency key per confirmation attempt/flow instance
  /// — generated once here, reused across every retry of the SAME
  /// submitted purchase (e.g. an ambiguous timeout followed by a manual
  /// re-tap of "Kaufen"). A genuinely new scan-confirm flow (this whole
  /// screen re-opened) gets a fresh key via a fresh widget instance.
  final String _idempotencyKey = generateIdempotencyKey();

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _onDetect(String code) async {
    setState(() {
      _stage = _Stage.lookingUp;
      _barcode = code;
    });
    try {
      final result = await ref
          .read(integrationsRepositoryProvider)
          .lookupBarcode(ref.read(activeWorkspaceIdProvider), code);
      if (!mounted) return;
      _applyResult(result);
    } on ApiException catch (e) {
      if (!mounted) return;
      final isProviderOutage = e.statusCode == 503 || e.isConnectionError;
      setState(() {
        _stage = isProviderOutage ? _Stage.providerError : _Stage.notFound;
        _lookupError = isProviderOutage
            ? 'Produktdaten derzeit nicht verfügbar.'
            : (e.statusCode == 422 ? 'Dieser Code konnte nicht gelesen werden.' : e.message);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.providerError;
        _lookupError = 'Produktdaten derzeit nicht verfügbar.';
      });
    }
  }

  void _applyResult(ProductLookupResult result) {
    if (!result.found) {
      setState(() => _stage = _Stage.notFound);
      return;
    }
    _name.text = result.productName ?? '';
    _brand = result.brand;
    // SPEC-018A: package metadata is a SUGGESTION only, prefilled into the
    // still-fully-editable quantity/unit fields — never submitted as
    // confirmed truth without the user seeing/being able to change it.
    if (result.packageQuantity != null && result.packageUnit != null) {
      _amount.text = _trimZeros(result.packageQuantity!);
      _unit = result.packageUnit!;
    }
    setState(() => _stage = _Stage.confirming);
  }

  static String _trimZeros(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

  double? _parse(String text) {
    final trimmed = text.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  Future<void> _submit() async {
    if (_submitting) return; // double-submit guard

    final name = _name.text.trim();
    final amount = _parse(_amount.text);
    final price = _parse(_price.text);

    if (name.isEmpty) {
      setState(() => _formError = 'Bitte einen Namen eingeben.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _formError = 'Bitte eine gültige Menge eingeben.');
      return;
    }
    if (price == null || price < 0) {
      setState(() => _formError = 'Bitte einen gültigen Preis eingeben.');
      return;
    }
    setState(() {
      _formError = null;
      _submitting = true;
    });

    try {
      await ref.read(shoppingControllerProvider.notifier).purchaseByBarcode(
            idempotencyKey: _idempotencyKey,
            itemName: name,
            amount: amount,
            unit: _unit,
            estPrice: price,
            barcode: _barcode,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _formError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _formError = 'Kauf fehlgeschlagen: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: switch (_stage) {
        _Stage.scanning => BarcodeScannerView(
            onDetect: _onDetect,
            onCancel: () => Navigator.of(context).pop(),
          ),
        _Stage.lookingUp => _LookingUpView(onCancel: () => Navigator.of(context).pop()),
        _Stage.confirming => _ConfirmView(
            headline: 'Produkt gefunden',
            found: true,
            brand: _brand,
            barcode: _barcode,
            nameController: _name,
            amountController: _amount,
            priceController: _price,
            unit: _unit,
            onUnitChanged: (u) => setState(() => _unit = u),
            error: _formError,
            submitting: _submitting,
            onCancel: () => Navigator.of(context).pop(),
            onSubmit: _submit,
          ),
        _Stage.notFound => _ConfirmView(
            headline: 'Nicht gefunden — bitte manuell eingeben',
            found: false,
            brand: null,
            barcode: _barcode,
            nameController: _name,
            amountController: _amount,
            priceController: _price,
            unit: _unit,
            onUnitChanged: (u) => setState(() => _unit = u),
            error: _formError,
            submitting: _submitting,
            onCancel: () => Navigator.of(context).pop(),
            onSubmit: _submit,
          ),
        _Stage.providerError => _ConfirmView(
            headline: _lookupError ?? 'Produktdaten derzeit nicht verfügbar.',
            found: false,
            brand: null,
            barcode: _barcode,
            nameController: _name,
            amountController: _amount,
            priceController: _price,
            unit: _unit,
            onUnitChanged: (u) => setState(() => _unit = u),
            error: _formError,
            submitting: _submitting,
            onCancel: () => Navigator.of(context).pop(),
            onSubmit: _submit,
          ),
      },
    );
  }
}

class _LookingUpView extends StatelessWidget {
  const _LookingUpView({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: Spacing.lg),
            Text('Produkt wird gesucht …', style: theme.textTheme.bodyMedium),
            const SizedBox(height: Spacing.lg),
            TextButton(onPressed: onCancel, child: const Text('Abbrechen')),
          ],
        ),
      ),
    );
  }
}

/// The one confirmation form — shared by the found/not-found/provider-error
/// branches (only header copy + prefill differ; the fields, validation, and
/// "Kaufen" action are identical). Every value shown here remains editable
/// up to the moment "Kaufen" is pressed — nothing is ever silently
/// submitted as confirmed truth.
class _ConfirmView extends StatelessWidget {
  const _ConfirmView({
    required this.headline,
    required this.found,
    required this.brand,
    required this.barcode,
    required this.nameController,
    required this.amountController,
    required this.priceController,
    required this.unit,
    required this.onUnitChanged,
    required this.error,
    required this.submitting,
    required this.onCancel,
    required this.onSubmit,
  });

  final String headline;
  final bool found;
  final String? brand;
  final String? barcode;
  final TextEditingController nameController;
  final TextEditingController amountController;
  final TextEditingController priceController;
  final String unit;
  final ValueChanged<String> onUnitChanged;
  final String? error;
  final bool submitting;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xl),
        child: ListView(
          children: [
            Row(
              children: [
                Icon(
                  found ? Icons.check_circle_rounded : Icons.help_outline_rounded,
                  color: found ? AppColors.success : AppColors.textMuted,
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(child: Text(headline, style: theme.textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              'Der Artikel wird sofort als Kauf erfasst und direkt in den '
              'Kühlschrank gebucht — nicht nur auf die Liste gesetzt.',
              style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: Spacing.lg),
            if (brand != null) ...[
              Text(brand!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
              const SizedBox(height: Spacing.sm),
            ],
            if (barcode != null && barcode!.isNotEmpty) ...[
              Text(
                'Barcode: $barcode',
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: Spacing.sm),
            ],
            TextField(
              controller: nameController,
              autofocus: !found,
              decoration: const InputDecoration(labelText: 'Produktname'),
            ),
            const SizedBox(height: Spacing.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: amountController,
                    autofocus: found,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    decoration: const InputDecoration(labelText: 'Menge'),
                  ),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    // `value:` (not `initialValue:`) — matches
                    // quick_add_sheet.dart's documented SDK-floor choice.
                    // ignore: deprecated_member_use
                    value: _units.contains(unit) ? unit : _units.first,
                    decoration: const InputDecoration(labelText: 'Einheit'),
                    items: [
                      for (final u in _units) DropdownMenuItem(value: u, child: Text(u)),
                    ],
                    onChanged: (value) {
                      if (value != null) onUnitChanged(value);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            TextField(
              controller: priceController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(
                labelText: 'Preis gesamt (€)',
                helperText: 'Der tatsächlich gezahlte Gesamtpreis — nie geschätzt.',
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: Spacing.md),
              Text(error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: Spacing.xl),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: submitting ? null : onCancel,
                    child: const Text('Abbrechen'),
                  ),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: Motion.fast,
                    child: FilledButton(
                      key: ValueKey(submitting),
                      onPressed: submitting ? null : onSubmit,
                      child: submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Kaufen'),
                    ),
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

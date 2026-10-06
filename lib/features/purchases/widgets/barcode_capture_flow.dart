import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/cache/resolution_cache.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/barcode_scanner_view.dart';
import '../../capture/product_code.dart';
import '../../auth/state/session_controller.dart';
import '../../integrations/data/integrations_repository.dart';
import '../../integrations/models/integration_models.dart';
import '../state/purchase_draft_controller.dart';

/// SPEC-024 barcode input method: scan -> resolve product metadata (via the
/// existing `GET /products/{ws}/lookup`, unchanged) -> confirm amount/price
/// -> add to the SAME Draft the receipt/manual methods write into. No
/// legacy `/shopping/{ws}/barcode-purchase` call anywhere in this flow.
Future<void> startBarcodeCaptureFlow(BuildContext context) async {
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const _BarcodeCaptureFlow()));
}

enum _Stage { scanning, lookingUp, confirming, providerError }

class _BarcodeCaptureFlow extends ConsumerStatefulWidget {
  const _BarcodeCaptureFlow();

  @override
  ConsumerState<_BarcodeCaptureFlow> createState() =>
      _BarcodeCaptureFlowState();
}

class _BarcodeCaptureFlowState extends ConsumerState<_BarcodeCaptureFlow> {
  _Stage _stage = _Stage.scanning;
  String? _barcode;
  ProductLookupResult? _lookup;
  String? _error;

  final _name = TextEditingController();
  final _amount = TextEditingController(text: '1');
  final _price = TextEditingController();
  String _unit = 'Stk';

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _onDetect(String raw) async {
    // Barcode OR QR: only a real product code (GTIN, plain or inside a GS1
    // element string / Digital Link) goes to the product-resolution path. Any
    // other QR content is refused here - no lookup, no product, no mutation.
    final code = parseProductCode(raw);
    if (code == null) {
      setState(() {
        _barcode = null;
        _lookup = null;
        _error = kNotAProductCodeMessage;
        _stage = _Stage.providerError;
      });
      return;
    }
    setState(() {
      _barcode = code;
      _stage = _Stage.lookingUp;
    });
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      // A previously resolved barcode / QR code needs no second network trip.
      // Only the RESOLUTION is cached (workspace-scoped, in memory); adding
      // the line below is always a fresh action.
      final cache = ref.read(resolutionCacheProvider);
      final result =
          cache.barcode(code) ??
          await ref
              .read(integrationsRepositoryProvider)
              .lookupBarcode(workspaceId, code);
      cache.putBarcode(result);
      if (!mounted) return;
      setState(() {
        _lookup = result;
        if (result.found) {
          _name.text = result.productName ?? '';
          if (result.packageQuantity != null && result.packageUnit != null) {
            _amount.text = result.packageQuantity.toString();
            _unit = result.packageUnit!;
          }
        }
        _stage = _Stage.confirming;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _stage = _Stage.providerError;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Produkt konnte nicht nachgeschlagen werden.';
        _stage = _Stage.providerError;
      });
    }
  }

  double? _parse(String raw) {
    final trimmed = raw.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  void _addAndFinish() {
    final itemName = _name.text.trim();
    final amount = _parse(_amount.text);
    if (itemName.isEmpty || amount == null || amount <= 0) {
      setState(() => _error = 'Bitte Name und Menge angeben.');
      return;
    }
    // The user CONFIRMED this name for the code: that mapping replaces any
    // stale cached resolution (a correction never leaves the old one behind).
    final barcode = _barcode;
    if (barcode != null) {
      final cache = ref.read(resolutionCacheProvider);
      if (_lookup?.found == true && _lookup?.productName == itemName) {
        cache.putBarcode(_lookup!);
      } else {
        cache.confirmBarcodeName(barcode, itemName, base: _lookup);
      }
    }
    ref
        .read(purchaseDraftControllerProvider.notifier)
        .addOrIncrementBarcodeLine(
          itemName: itemName,
          amount: amount,
          unit: _unit,
          lineTotal: _parse(_price.text),
          barcode: _barcode,
        );
    Navigator.of(context).pop();
  }

  void _scanAnother() {
    setState(() {
      _barcode = null;
      _lookup = null;
      _error = null;
      _name.clear();
      _amount.text = '1';
      _price.clear();
      _unit = 'Stk';
      _stage = _Stage.scanning;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Barcode scannen')),
      body: SafeArea(
        child: switch (_stage) {
          _Stage.scanning => ref.watch(barcodeScannerBuilderProvider)(
            _onDetect,
            () => Navigator.of(context).pop(),
          ),
          _Stage.lookingUp => const Center(child: CircularProgressIndicator()),
          _Stage.providerError => _ErrorView(
            message: _error ?? 'Unbekannter Fehler.',
            onRetry: _scanAnother,
          ),
          _Stage.confirming => _ConfirmView(
            found: _lookup?.found ?? false,
            nameController: _name,
            amountController: _amount,
            priceController: _price,
            unit: _unit,
            onUnitChanged: (u) => setState(() => _unit = u),
            error: _error,
            onAdd: _addAndFinish,
            onScanAnother: _scanAnother,
          ),
        },
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 40,
              color: AppColors.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              child: const Text('Erneut scannen'),
            ),
          ],
        ),
      ),
    );
  }
}

const List<String> _kUnits = ['Stk', 'g', 'kg', 'ml', 'l', 'Pkg'];

class _ConfirmView extends StatelessWidget {
  const _ConfirmView({
    required this.found,
    required this.nameController,
    required this.amountController,
    required this.priceController,
    required this.unit,
    required this.onUnitChanged,
    required this.error,
    required this.onAdd,
    required this.onScanAnother,
  });

  final bool found;
  final TextEditingController nameController;
  final TextEditingController amountController;
  final TextEditingController priceController;
  final String unit;
  final ValueChanged<String> onUnitChanged;
  final String? error;
  final VoidCallback onAdd;
  final VoidCallback onScanAnother;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            found
                ? 'Produkt gefunden — bitte prüfen'
                : 'Produkt unbekannt — bitte ergänzen',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Vorschlag, nicht bestätigt — du kannst alles anpassen.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: nameController,
            autofocus: !found,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Artikelname'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(hintText: 'Menge'),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 110,
                child: DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: _kUnits.contains(unit) ? unit : _kUnits.first,
                  dropdownColor: AppColors.surfaceElevated,
                  items: [
                    for (final u in _kUnits)
                      DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (u) {
                    if (u != null) onUnitChanged(u);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: priceController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              hintText: 'Preis (optional)',
              prefixIcon: Icon(Icons.euro_rounded, color: AppColors.textMuted),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            Text(
              error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.error,
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Zum Kauf hinzufügen'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onScanAnother,
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: const Text('Weiteren Barcode scannen'),
          ),
        ],
      ),
    );
  }
}

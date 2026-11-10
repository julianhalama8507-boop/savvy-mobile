import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../capture/product_code.dart';
import 'scan_inventory_offer.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/barcode_scanner_view.dart';
import '../../integrations/data/integrations_repository.dart';
import '../../integrations/models/integration_models.dart';
import '../models/calories_models.dart';
import '../models/food_search_models.dart';
import '../state/calories_controller.dart';

/// Opens the scan-to-log flow as a full-screen route (the camera needs the
/// full viewport, unlike the manual-log bottom sheet).
///
/// SPEC-011B Phase 2 boundary, strictly in this order and never collapsed:
///   camera/code scan → backend lookup → user confirmation → log creation.
/// No step is skipped, and no nutrition value is invented anywhere in this
/// file — everything either comes from the backend response or from what
/// the person typed themselves.
///
/// SPEC-015C upgrade: when OpenFoodFacts genuinely resolves the barcode to
/// usable per-100g nutrition, submission goes through the same
/// server-authoritative `POST /nutrition/{workspace_id}/logs/from-food`
/// command the USDA search flow uses (`provider: 'openfoodfacts'`,
/// `external_id: <barcode>`) — the scanned kcal/macros shown here are only
/// ever a preview, never the value actually persisted. When the barcode is
/// unrecognized (or the provider result can't be used for authoritative
/// logging — e.g. a non-per-100g basis), the flow degrades to a manual
/// entry, exactly as before, with `source: 'manual'`.
Future<void> showScanLogSheet(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _ScanLogFlow()),
  );
}

enum _ScanStage { scanning, lookingUp, confirmingCatalog, confirmingManual, lookupFailed }

class _ScanLogFlow extends ConsumerStatefulWidget {
  const _ScanLogFlow();

  @override
  ConsumerState<_ScanLogFlow> createState() => _ScanLogFlowState();
}

class _ScanLogFlowState extends ConsumerState<_ScanLogFlow> {
  _ScanStage _stage = _ScanStage.scanning;
  String? _lookupError;
  String? _barcode;
  ProductLookupResult? _result;

  // Catalog (authoritative) path — quantity only, no macro fields, since
  // the persisted values are always backend-computed for this path.
  final _catalogGrams = TextEditingController(text: '100');
  String? _catalogError;

  // FPD-01 C: the idempotency key of the current confirmation. Kept across a
  // failed/unanswered submit of the SAME food and quantity (so a retry is
  // answered with the existing entry instead of logging twice); replaced as
  // soon as the person changes what they confirm.
  String? _confirmKey;
  String? _confirmKeyFor;

  // Manual-fallback path — identical shape to manual_log_sheet.dart.
  final _name = TextEditingController();
  final _kcal = TextEditingController();
  final _grams = TextEditingController();
  final _carbs = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  String? _manualError;

  @override
  void dispose() {
    _catalogGrams.dispose();
    _name.dispose();
    _kcal.dispose();
    _grams.dispose();
    _carbs.dispose();
    _protein.dispose();
    _fat.dispose();
    super.dispose();
  }

  Future<void> _onDetect(String raw) async {
    // Same rule as the purchase scanner: only a real product code (EAN/GTIN,
    // GS1 element string or Digital Link) is looked up. A website, a Wi-Fi
    // code or free text is not a product - no lookup, nothing is logged.
    final code = parseProductCode(raw);
    if (code == null) {
      setState(() {
        _stage = _ScanStage.lookupFailed;
        _lookupError = kNotAProductCodeMessage;
      });
      return;
    }
    setState(() {
      _stage = _ScanStage.lookingUp;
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
      setState(() {
        _stage = _ScanStage.lookupFailed;
        _lookupError = e.statusCode == 422
            ? 'Dieser Code konnte nicht gelesen werden.'
            : e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _ScanStage.lookupFailed;
        _lookupError = 'Suche fehlgeschlagen: $e';
      });
    }
  }

  /// Branches on whether the result is genuinely usable for authoritative
  /// catalog logging — per-100g basis with all four macros present, which
  /// is what the backend's catalog-log command requires (see
  /// `savvy/domain/nutrition/router.py::create_nutrition_log_from_food`).
  /// A `found: false` result, or a found-but-unusable one, falls back to
  /// manual entry exactly as before — never a guess at missing data.
  void _applyResult(ProductLookupResult result) {
    _result = result;
    final usableForCatalog = result.found &&
        result.nutritionBasis == NutritionBasis.per100g &&
        result.kcal != null &&
        result.proteinG != null &&
        result.carbsG != null &&
        result.fatG != null;

    if (usableForCatalog) {
      setState(() => _stage = _ScanStage.confirmingCatalog);
      return;
    }

    // Manual fallback — prefill whatever partial data exists (e.g. a name
    // without complete macros), the person fills in the rest themselves.
    if (result.found) {
      _name.text = result.productName ?? '';
      if (result.kcal != null) _grams.text = '100';
    }
    setState(() => _stage = _ScanStage.confirmingManual);
  }

  double? _parse(String text) {
    final trimmed = text.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  Future<void> _submitCatalog() async {
    final barcode = _barcode;
    if (barcode == null) return;
    final grams = _parse(_catalogGrams.text);
    if (grams == null || grams <= 0) {
      setState(() => _catalogError = 'Bitte eine gültige Menge in Gramm eingeben.');
      return;
    }
    setState(() => _catalogError = null);

    final fingerprint = '$barcode|$grams';
    if (_confirmKey == null || _confirmKeyFor != fingerprint) {
      _confirmKey = generateIdempotencyKey();
      _confirmKeyFor = fingerprint;
    }
    final ok = await ref.read(caloriesUiControllerProvider.notifier).submitFromFood(
          LogFromFoodRequest(
            provider: 'openfoodfacts',
            externalId: barcode,
            quantityValue: grams,
            clientKey: _confirmKey,
          ),
        );
    if (!mounted) return;
    if (ok) {
      _confirmKey = null;
      _confirmKeyFor = null;
      // Optional, after the consumption is safely logged: may this come out of
      // the stock? Nothing happens unless the person picks a row.
      await offerInventoryDeduction(
        context,
        ref,
        barcode: barcode,
        productName: _result?.productName,
        consumedGrams: grams,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    }
  }

  Future<void> _submitManual() async {
    final name = _name.text.trim();
    final kcal = _parse(_kcal.text);

    if (name.isEmpty) {
      setState(() => _manualError = 'Bitte einen Namen eingeben.');
      return;
    }
    if (kcal == null || kcal <= 0) {
      setState(() => _manualError = 'Bitte gültige Kalorien eingeben.');
      return;
    }
    for (final field in [_grams, _carbs, _protein, _fat]) {
      if (field.text.trim().isNotEmpty && _parse(field.text) == null) {
        setState(() => _manualError = 'Bitte gültige Zahlen eingeben.');
        return;
      }
    }
    setState(() => _manualError = null);

    final request = FoodLogRequest(
      name: name,
      kcal: kcal,
      grams: _parse(_grams.text),
      source: 'manual',
      carbsG: _parse(_carbs.text),
      proteinG: _parse(_protein.text),
      fatG: _parse(_fat.text),
    );

    final ok = await ref.read(caloriesUiControllerProvider.notifier).submitManualLog(request);
    if (!mounted) return;
    if (ok) Navigator.of(context).pop();
  }

  void _retryScan() {
    setState(() {
      _stage = _ScanStage.scanning;
      _lookupError = null;
      _result = null;
      _barcode = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: switch (_stage) {
        // The one scanner engine through its test seam (camera-free in tests).
        _ScanStage.scanning => ref.watch(barcodeScannerBuilderProvider)(
            _onDetect,
            () => Navigator.of(context).pop(),
          ),
        _ScanStage.lookingUp => _LookingUpView(onCancel: () => Navigator.of(context).pop()),
        _ScanStage.lookupFailed => _LookupFailedView(
            message: _lookupError ?? 'Unbekannter Fehler.',
            onRetry: _retryScan,
            onCancel: () => Navigator.of(context).pop(),
          ),
        _ScanStage.confirmingCatalog => _CatalogConfirmView(
            result: _result!,
            gramsController: _catalogGrams,
            error: _catalogError,
            onCancel: () => Navigator.of(context).pop(),
            onSubmit: _submitCatalog,
          ),
        _ScanStage.confirmingManual => _ManualConfirmView(
            found: _result?.found ?? false,
            name: _name,
            kcal: _kcal,
            grams: _grams,
            carbs: _carbs,
            protein: _protein,
            fat: _fat,
            error: _manualError,
            onCancel: () => Navigator.of(context).pop(),
            onSubmit: _submitManual,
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

class _LookupFailedView extends StatelessWidget {
  const _LookupFailedView({
    required this.message,
    required this.onRetry,
    required this.onCancel,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 40, color: AppColors.error),
              const SizedBox(height: Spacing.md),
              Text('Scan fehlgeschlagen',
                  style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: Spacing.xs),
              Text(message,
                  style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
                  textAlign: TextAlign.center),
              const SizedBox(height: Spacing.lg),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(onPressed: onCancel, child: const Text('Abbrechen')),
                  const SizedBox(width: Spacing.md),
                  FilledButton(onPressed: onRetry, child: const Text('Erneut scannen')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The authoritative catalog path: a real OpenFoodFacts product was found
/// with usable per-100g nutrition. Only quantity is entered here — the
/// preview below is display-only (see this file's header); submit sends
/// only `provider`/`external_id`/`quantity`, never the previewed numbers.
class _CatalogConfirmView extends ConsumerWidget {
  const _CatalogConfirmView({
    required this.result,
    required this.gramsController,
    required this.error,
    required this.onCancel,
    required this.onSubmit,
  });

  final ProductLookupResult result;
  final TextEditingController gramsController;
  final String? error;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ui = ref.watch(caloriesUiControllerProvider);
    final displayError = error ?? ui.submitError;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xl),
        child: ListView(
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppColors.success),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: Text(result.productName ?? 'Produkt gefunden',
                      style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            if (result.brand != null) ...[
              const SizedBox(height: Spacing.xs),
              Text(result.brand!,
                  style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted)),
            ],
            const SizedBox(height: Spacing.lg),
            _PortionChips(result: result, gramsController: gramsController),
            TextField(
              controller: gramsController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Menge (g)'),
            ),
            const SizedBox(height: Spacing.lg),
            AnimatedBuilder(
              animation: gramsController,
              builder: (context, _) => _CatalogPreview(
                result: result,
                gramsText: gramsController.text,
              ),
            ),
            const SizedBox(height: Spacing.md),
            Text(
              kConsumptionEffectNotice,
              key: const Key('consumption-effect-notice'),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            if (displayError != null) ...[
              const SizedBox(height: Spacing.md),
              Text(displayError,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: Spacing.xl),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: onCancel, child: const Text('Abbrechen')),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: Motion.fast,
                    child: FilledButton(
                      key: ValueKey(ui.isSubmitting),
                      onPressed: ui.isSubmitting ? null : onSubmit,
                      child: ui.isSubmitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Loggen'),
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

/// What a confirmed scan does - and does not do (FPD-01 rule 1/5).
const String kConsumptionEffectNotice =
    'Das erfasst nur deine Ernährung. Einkaufsliste, Vorrat und Ausgaben '
    'bleiben unverändert.';

/// ¼ / ½ / ganze Packung - offered ONLY when the package size is known in grams
/// from the product data. No size = no preset (the gram field stays the only
/// input); a size is never guessed, and ml are never treated as grams.
class _PortionChips extends StatelessWidget {
  const _PortionChips({required this.result, required this.gramsController});

  final ProductLookupResult result;
  final TextEditingController gramsController;

  @override
  Widget build(BuildContext context) {
    final total = result.packageQuantity;
    if (total == null || total <= 0 || result.packageUnit?.toLowerCase() != 'g') {
      return const SizedBox.shrink();
    }
    String fmt(double v) =>
        v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
    final options = <(String, String, double)>[
      ('quarter', '¼ Packung', total / 4),
      ('half', '½ Packung', total / 2),
      ('whole', 'Ganze Packung', total),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Wrap(
        spacing: Spacing.sm,
        children: [
          for (final (id, label, grams) in options)
            ActionChip(
              key: Key('portion-$id'),
              label: Text('$label · ${fmt(grams)} g'),
              onPressed: () => gramsController.text = fmt(grams),
            ),
        ],
      ),
    );
  }
}

class _CatalogPreview extends StatelessWidget {
  const _CatalogPreview({required this.result, required this.gramsText});

  final ProductLookupResult result;
  final String gramsText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final grams = double.tryParse(gramsText.trim().replaceAll(',', '.'));
    final factor = (grams != null && grams > 0) ? grams / 100 : null;
    String scaled(double? per100g) =>
        (factor == null || per100g == null) ? '—' : (per100g * factor).toStringAsFixed(1);

    return Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('VORSCHAU (UNVERBINDLICH)', style: theme.textTheme.labelMedium),
          const SizedBox(height: Spacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _Stat(label: 'kcal', value: scaled(result.kcal)),
              _Stat(label: 'Protein', value: '${scaled(result.proteinG)} g'),
              _Stat(label: 'Carbs', value: '${scaled(result.carbsG)} g'),
              _Stat(label: 'Fett', value: '${scaled(result.fatG)} g'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(value, style: theme.textTheme.titleMedium),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

/// Manual fallback — identical fields/shape to `manual_log_sheet.dart`,
/// used whenever the barcode wasn't recognized or the provider result
/// can't support authoritative catalog logging (see
/// `_ScanLogFlowState._applyResult`).
class _ManualConfirmView extends ConsumerWidget {
  const _ManualConfirmView({
    required this.found,
    required this.name,
    required this.kcal,
    required this.grams,
    required this.carbs,
    required this.protein,
    required this.fat,
    required this.error,
    required this.onCancel,
    required this.onSubmit,
  });

  final bool found;
  final TextEditingController name;
  final TextEditingController kcal;
  final TextEditingController grams;
  final TextEditingController carbs;
  final TextEditingController protein;
  final TextEditingController fat;
  final String? error;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;

  Widget _field(TextEditingController c, String label, {bool numeric = true}) {
    return TextField(
      controller: c,
      keyboardType:
          numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      inputFormatters: numeric
          ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))]
          : null,
      decoration: InputDecoration(labelText: label),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ui = ref.watch(caloriesUiControllerProvider);
    final displayError = error ?? ui.submitError;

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
                Expanded(
                  child: Text(
                    found
                        ? 'Produkt gefunden — bitte Nährwerte ergänzen'
                        : 'Nicht gefunden — bitte manuell ausfüllen',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              'Bitte prüfen und bestätigen, bevor der Eintrag gespeichert wird.',
              style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: Spacing.lg),
            _field(name, 'Produktname', numeric: false),
            const SizedBox(height: Spacing.md),
            Row(
              children: [
                Expanded(child: _field(kcal, 'Kalorien (kcal)')),
                const SizedBox(width: Spacing.md),
                Expanded(child: _field(grams, 'Menge (g)')),
              ],
            ),
            const SizedBox(height: Spacing.md),
            Text('MAKROS (OPTIONAL)', style: theme.textTheme.labelMedium),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(child: _field(carbs, 'Carbs (g)')),
                const SizedBox(width: Spacing.sm),
                Expanded(child: _field(protein, 'Protein (g)')),
                const SizedBox(width: Spacing.sm),
                Expanded(child: _field(fat, 'Fett (g)')),
              ],
            ),
            if (displayError != null) ...[
              const SizedBox(height: Spacing.md),
              Text(displayError,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: Spacing.xl),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: onCancel, child: const Text('Abbrechen')),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: Motion.fast,
                    child: FilledButton(
                      key: ValueKey(ui.isSubmitting),
                      onPressed: ui.isSubmitting ? null : onSubmit,
                      child: ui.isSubmitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Loggen'),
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

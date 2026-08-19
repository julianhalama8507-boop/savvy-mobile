import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/barcode_scanner_view.dart';
import '../../integrations/data/integrations_repository.dart';
import '../../integrations/models/integration_models.dart';
import '../models/calories_models.dart';
import '../state/calories_controller.dart';

/// Opens the scan-to-log flow as a full-screen route (the camera needs the
/// full viewport, unlike the manual-log bottom sheet).
///
/// SPEC-011B Phase 2 boundary, strictly in this order and never collapsed:
///   camera/code scan → backend lookup → user confirmation → log creation.
/// No step is skipped, and no nutrition value is invented anywhere in this
/// file — everything either comes from the backend response or from what
/// the person typed themselves.
Future<void> showScanLogSheet(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _ScanLogFlow()),
  );
}

enum _ScanStage { scanning, lookingUp, confirming, lookupFailed }

class _ScanLogFlow extends ConsumerStatefulWidget {
  const _ScanLogFlow();

  @override
  ConsumerState<_ScanLogFlow> createState() => _ScanLogFlowState();
}

class _ScanLogFlowState extends ConsumerState<_ScanLogFlow> {
  _ScanStage _stage = _ScanStage.scanning;
  String? _lookupError;
  ProductLookupResult? _result;

  final _name = TextEditingController();
  final _kcal = TextEditingController();
  final _grams = TextEditingController();
  final _carbs = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  String? _formError;

  @override
  void dispose() {
    _name.dispose();
    _kcal.dispose();
    _grams.dispose();
    _carbs.dispose();
    _protein.dispose();
    _fat.dispose();
    super.dispose();
  }

  Future<void> _onDetect(String code) async {
    setState(() => _stage = _ScanStage.lookingUp);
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

  /// Pre-fills the confirmation form from the backend's answer only. A
  /// `found: false` result is not an error — it just means nothing to
  /// prefill, so the person fills in the name/calories themselves, exactly
  /// like a manual entry (with `source: 'barcode'` preserved for tracking).
  void _applyResult(ProductLookupResult result) {
    _result = result;
    if (result.found) {
      _name.text = result.productName ?? '';
      // reportedBasisGrams is the gram amount kcal/macros are reported
      // for (100g, or the backend's serving/package size) — null means
      // the basis couldn't be determined safely, so nothing is prefilled
      // rather than guessing.
      final basisGrams = result.reportedBasisGrams;
      if (basisGrams != null && basisGrams > 0) {
        // Prefill "grams eaten" with the reported basis as a starting
        // point the person adjusts — not a silently assumed total.
        _grams.text = _trim(basisGrams);
        if (result.kcal != null) _kcal.text = _trim(result.kcal!);
        if (result.carbsG != null) _carbs.text = _trim(result.carbsG!);
        if (result.proteinG != null) _protein.text = _trim(result.proteinG!);
        if (result.fatG != null) _fat.text = _trim(result.fatG!);
      }
      // If basisGrams is null, every field above stays blank — an
      // unrecognized nutrition basis must never be silently treated as
      // per-100g.
    }
    setState(() => _stage = _ScanStage.confirming);
  }

  String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  double? _parse(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed.replaceAll(',', '.'));
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final kcal = _parse(_kcal.text);

    if (name.isEmpty) {
      setState(() => _formError = 'Bitte einen Namen eingeben.');
      return;
    }
    if (kcal == null || kcal <= 0) {
      setState(() => _formError = 'Bitte gültige Kalorien eingeben.');
      return;
    }
    for (final field in [_grams, _carbs, _protein, _fat]) {
      if (field.text.trim().isNotEmpty && _parse(field.text) == null) {
        setState(() => _formError = 'Bitte gültige Zahlen eingeben.');
        return;
      }
    }
    setState(() => _formError = null);

    final request = FoodLogRequest(
      name: name,
      kcal: kcal,
      grams: _parse(_grams.text),
      // Only a genuinely per-100g figure may be forwarded under this
      // field's contract — a per-serving/per-package value mislabeled as
      // per-100g would silently corrupt any later recompute.
      kcalPer100:
          _result?.nutritionBasis == NutritionBasis.per100g ? _result?.kcal : null,
      // Mirrors the backend's `NutritionLogSource.barcode_scan` enum value
      // exactly (SPEC-011F) — 'barcode' alone is not a valid member and
      // would 422.
      source: 'barcode_scan',
      carbsG: _parse(_carbs.text),
      proteinG: _parse(_protein.text),
      fatG: _parse(_fat.text),
    );

    final ok = await ref
        .read(caloriesUiControllerProvider.notifier)
        .submitManualLog(request);
    if (!mounted) return;
    if (ok) Navigator.of(context).pop();
  }

  void _retryScan() {
    setState(() {
      _stage = _ScanStage.scanning;
      _lookupError = null;
      _result = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: switch (_stage) {
        _ScanStage.scanning => BarcodeScannerView(
            onDetect: _onDetect,
            onCancel: () => Navigator.of(context).pop(),
          ),
        _ScanStage.lookingUp => _LookingUpView(onCancel: () => Navigator.of(context).pop()),
        _ScanStage.lookupFailed => _LookupFailedView(
            message: _lookupError ?? 'Unbekannter Fehler.',
            onRetry: _retryScan,
            onCancel: () => Navigator.of(context).pop(),
          ),
        _ScanStage.confirming => _ConfirmView(
            found: _result?.found ?? false,
            name: _name,
            kcal: _kcal,
            grams: _grams,
            carbs: _carbs,
            protein: _protein,
            fat: _fat,
            error: _formError,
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

class _ConfirmView extends ConsumerWidget {
  const _ConfirmView({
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
                    found ? 'Produkt gefunden' : 'Nicht gefunden — bitte manuell ausfüllen',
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
            Text('MAKROS (OPTIONAL — NICHT VOM SCAN GELIEFERT)',
                style: theme.textTheme.labelMedium),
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

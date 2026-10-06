import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cache/resolution_cache.dart';
import '../../../../core/design/spacing.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/barcode_scanner_view.dart';
import '../../../auth/state/session_controller.dart';
import '../../../capture/product_code.dart';
import '../../../integrations/data/integrations_repository.dart';
import '../../../integrations/models/integration_models.dart';
import '../../../kitchen/data/inventory_repository.dart';
import '../../../kitchen/widgets/kitchen_audit_sheet.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../../state/onboarding_inventory_gate.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 10, Inventory Genesis - now the signed GATE:
/// onboarding cannot be left from here (or completed at all) until the active
/// workspace holds at least one REAL, server-persisted inventory item.
///
/// * every item goes through the canonical [InventoryRepository.addItem] - the
///   same call Kitchen's Quick-Add uses - and only a confirmed write counts;
/// * the gate itself is the server's own count
///   ([onboardingInventoryCountProvider]), not a local counter, so a draft
///   checkbox, a cached flag or an add that silently failed can never open it;
/// * a manual path always exists (voice via the Kitchen Audit sheet is an
///   optional shortcut); there is no "later" / skip;
/// * nothing is invented: the starter basics only prefill a NAME, the amount
///   and unit start empty and must be entered, price and best-before date are
///   optional and simply omitted when unknown.
class InventoryGenesisScreen extends ConsumerStatefulWidget {
  const InventoryGenesisScreen({super.key});

  @override
  ConsumerState<InventoryGenesisScreen> createState() =>
      _InventoryGenesisScreenState();
}

class _InventoryGenesisScreenState
    extends ConsumerState<InventoryGenesisScreen> {
  static const _unitChoices = ['Stk', 'g', 'kg', 'ml', 'l'];

  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _unitController = TextEditingController();
  final _priceController = TextEditingController();
  DateTime? _expiry;

  bool _submitting = false;
  bool _advancing = false;
  bool _resolving = false;
  String? _error;
  String? _hint;

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _unitController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? DateTime.now().add(const Duration(days: 7)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  /// SCANNER path: the SAME scanner engine as the root Product Capture
  /// (barcode and QR). A scan only PREFILLS the form from the existing product
  /// resolution; nothing is persisted until the user confirms the quantity and
  /// taps "Artikel hinzufügen" (canonical [InventoryRepository.addItem]).
  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (routeContext) => _ScanRoute(),
      ),
    );
    if (raw == null || !mounted) return;
    final code = parseProductCode(raw);
    if (code == null) {
      setState(() {
        _error = kNotAProductCodeMessage;
        _hint = null;
      });
      return;
    }
    setState(() {
      _resolving = true;
      _error = null;
      _hint = null;
    });
    try {
      final cache = ref.read(resolutionCacheProvider);
      final ProductLookupResult result =
          cache.barcode(code) ??
          await ref
              .read(integrationsRepositoryProvider)
              .lookupBarcode(ref.read(activeWorkspaceIdProvider), code);
      cache.putBarcode(result);
      if (!mounted) return;
      setState(() {
        _resolving = false;
        if (result.found && (result.productName ?? '').isNotEmpty) {
          _nameController.text = result.productName!;
          final quantity = result.packageQuantity;
          final unit = result.packageUnit;
          if (quantity != null && unit != null && quantity > 0) {
            // The product's own package size - shown, editable, and still
            // only saved by the explicit button below.
            _amountController.text = quantity.toString();
            _unitController.text = unit;
            _hint = 'Packungsgröße übernommen – bitte Menge prüfen.';
          } else {
            _amountController.clear();
            _unitController.clear();
            _hint = 'Wie viel hast du davon? Bitte Menge und Einheit angeben.';
          }
        } else {
          _hint = 'Produkt unbekannt – bitte Namen und Menge eingeben.';
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _error = 'Produkt konnte nicht nachgeschlagen werden.';
      });
    }
  }

  Future<void> _addItem() async {
    final name = _nameController.text.trim();
    final amount = double.tryParse(
      _amountController.text.trim().replaceAll(',', '.'),
    );
    final unit = _unitController.text.trim();
    final priceText = _priceController.text.trim();
    final price =
        priceText.isEmpty
            ? null
            : double.tryParse(priceText.replaceAll(',', '.'));
    if (name.isEmpty || amount == null || amount <= 0 || unit.isEmpty) {
      setState(() => _error = 'Bitte Artikel, Menge und Einheit angeben.');
      return;
    }
    if (priceText.isNotEmpty && (price == null || price < 0)) {
      setState(() => _error = 'Der Preis ist keine gültige Zahl.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final workspaceId = ref.read(activeWorkspaceIdProvider);
      await ref
          .read(inventoryRepositoryProvider)
          .addItem(
            workspaceId,
            itemName: name,
            category: 'Sonstiges',
            expirationDate: _expiry,
            amount: amount,
            unit: unit,
            pricePerUnit: price,
          );
      if (!mounted) return;
      setState(() {
        _nameController.clear();
        _amountController.clear();
        _unitController.clear();
        _priceController.clear();
        _expiry = null;
        _submitting = false;
        _hint = null;
      });
      // The gate re-reads the server: only a confirmed write opens it.
      ref.invalidate(onboardingInventoryCountProvider);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error =
            'Der Artikel konnte nicht gespeichert werden. Bitte versuche es erneut.';
      });
    }
  }

  Future<void> _continue() async {
    if (_advancing) return;
    setState(() {
      _advancing = true;
      _error = null;
    });
    try {
      // Re-read at the moment of leaving: the decision is the server's.
      ref.invalidate(onboardingInventoryCountProvider);
      final count = await ref.read(onboardingInventoryCountProvider.future);
      if (!mounted) return;
      if (count < kMinimumOnboardingInventoryItems) {
        setState(() {
          _advancing = false;
          _error = 'Es ist noch kein Artikel gespeichert.';
        });
        return;
      }
      ref
          .read(onboardingFlowProvider.notifier)
          .setInventoryGenesisStatus(InventoryGenesisStatus.completed);
      ref
          .read(premiumOnboardingStageProvider.notifier)
          .goTo(PremiumOnboardingStage.firstProof);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _advancing = false;
        _error =
            'Dein Vorrat konnte nicht geprüft werden. Bitte versuche es erneut.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = ref.watch(onboardingInventoryCountProvider);
    final saved = count.valueOrNull ?? 0;
    final canContinue = saved >= kMinimumOnboardingInventoryItems;

    final String subtitle;
    if (count.hasError) {
      subtitle = 'Dein Vorrat konnte nicht geprüft werden.';
    } else if (count.isLoading && !count.hasValue) {
      subtitle = 'Dein Vorrat wird geprüft …';
    } else if (saved == 0) {
      subtitle =
          'Füge mindestens einen Artikel hinzu, den du wirklich da hast.';
    } else {
      subtitle =
          saved == 1 ? '1 Artikel gespeichert.' : '$saved Artikel gespeichert.';
    }

    return PremiumOnboardingScaffold(
      stageIndex: 6,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Werfen wir einen Blick in deine Küche.',
              subtitle: subtitle,
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            // The SAME Kitchen Audit voice/text flow used in Kitchen itself
            // (mic → transcribe → editable candidates → explicit confirm) —
            // an optional shortcut; the manual form below always works.
            OutlinedButton.icon(
              key: const ValueKey('genesis-scan-button'),
              onPressed: _resolving ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: Text(
                _resolving ? 'Produkt wird gesucht …' : 'Produkt scannen',
              ),
            ),
            const SizedBox(height: Spacing.xs),
            OutlinedButton.icon(
              key: const ValueKey('genesis-voice-button'),
              onPressed:
                  () => showKitchenAuditSheet(
                    context,
                    onItemsSaved: (_) {
                      if (mounted) {
                        ref.invalidate(onboardingInventoryCountProvider);
                      }
                    },
                  ),
              icon: const Icon(Icons.mic_rounded),
              label: const Text('Per Sprache hinzufügen'),
            ),
            const SizedBox(height: Spacing.md),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in KickstartItem.basics)
                  ActionChip(
                    key: ValueKey('genesis-preset-${item.key}'),
                    label: Text('${item.emoji} ${item.label}'),
                    // Only the NAME is prefilled; the amount is always asked.
                    onPressed: () => _nameController.text = item.label,
                  ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            TextField(
              key: const ValueKey('genesis-name'),
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Artikel'),
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('genesis-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Menge'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: TextField(
                    key: const ValueKey('genesis-unit'),
                    controller: _unitController,
                    decoration: const InputDecoration(labelText: 'Einheit'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            Wrap(
              spacing: 8,
              children: [
                for (final unit in _unitChoices)
                  ChoiceChip(
                    key: ValueKey('genesis-unit-$unit'),
                    label: Text(unit),
                    selected: _unitController.text == unit,
                    onSelected:
                        (_) => setState(() => _unitController.text = unit),
                  ),
              ],
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('genesis-price'),
                    controller: _priceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Preis pro Einheit (optional)',
                    ),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _pickExpiry,
                    child: Text(
                      _expiry == null
                          ? 'MHD (optional)'
                          : 'MHD: ${_expiry!.day}.${_expiry!.month}.${_expiry!.year}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            FilledButton(
              key: const ValueKey('genesis-add'),
              onPressed: _submitting ? null : _addItem,
              child:
                  _submitting
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                      : const Text('Artikel hinzufügen'),
            ),
            if (_hint != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                _hint!,
                key: const ValueKey('genesis-hint'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                _error!,
                key: const ValueKey('genesis-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            ],
            if (count.hasError) ...[
              const SizedBox(height: Spacing.sm),
              TextButton.icon(
                key: const ValueKey('genesis-retry'),
                onPressed:
                    () => ref.invalidate(onboardingInventoryCountProvider),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Erneut prüfen'),
              ),
            ],
            const SizedBox(height: Spacing.lg),
            FilledButton.tonal(
              key: const ValueKey('genesis-continue'),
              onPressed: canContinue && !_advancing ? _continue : null,
              child:
                  _advancing
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                      : const Text('Weiter'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The shared scanner in its own full-screen route; pops the decoded string.
class _ScanRoute extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: ref.watch(barcodeScannerBuilderProvider)(
          (code) => Navigator.of(context).pop(code),
          () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}

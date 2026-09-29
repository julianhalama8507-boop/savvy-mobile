import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../auth/state/session_controller.dart';
import '../../../kitchen/data/inventory_repository.dart';
import '../../../kitchen/widgets/kitchen_audit_sheet.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 10, Inventory Genesis.
///
/// The Inventory HTTP router IS registered and working on the current
/// backend (`POST /inventory/{workspace_id}` — verified against
/// `savvy/main.py`'s router registration and exercised elsewhere in this
/// app by the real Kitchen Quick-Add flow) — an earlier comment in this
/// codebase claiming otherwise (`OnboardingDraft`'s `KickstartItem` doc
/// comment) was stale. This screen therefore performs a REAL quick-add,
/// one real item at a time, through the exact same
/// [InventoryRepository.addItem] call Kitchen's own Quick-Add uses —
/// [InventoryGenesisStatus.completed] is only ever set once at least one
/// item has genuinely been persisted this way.
///
/// Deliberately NOT a one-tap "add these 5 staples" bulk action: that
/// would require inventing a price and expiry date for each item the user
/// never actually provided, which is exactly the "fake inventory
/// knowledge" this contract forbids. [_StagedItem] instead reuses
/// `KickstartItem.basics`' curated names purely as tap-to-prefill NAME
/// suggestions — nothing is written until the user reviews and submits a
/// real amount/price/expiry for that one item.
class InventoryGenesisScreen extends ConsumerStatefulWidget {
  const InventoryGenesisScreen({super.key});

  @override
  ConsumerState<InventoryGenesisScreen> createState() =>
      _InventoryGenesisScreenState();
}

class _InventoryGenesisScreenState
    extends ConsumerState<InventoryGenesisScreen> {
  final _nameController = TextEditingController();
  final _amountController = TextEditingController(text: '1');
  final _unitController = TextEditingController(text: 'Stück');
  final _priceController = TextEditingController();
  DateTime _expiry = DateTime.now().add(const Duration(days: 7));

  int _addedCount = 0;
  bool _submitting = false;
  String? _error;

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
      initialDate: _expiry,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  Future<void> _addItem() async {
    final name = _nameController.text.trim();
    final amount = double.tryParse(_amountController.text.replaceAll(',', '.'));
    final price = double.tryParse(_priceController.text.replaceAll(',', '.'));
    final unit = _unitController.text.trim();
    if (name.isEmpty || amount == null || price == null || unit.isEmpty) {
      setState(() => _error = 'Bitte alle Felder ausfüllen.');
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
        _addedCount++;
        _nameController.clear();
        _priceController.clear();
        _submitting = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Artikel konnte nicht gespeichert werden: $e';
      });
    }
  }

  void _finish() {
    ref
        .read(onboardingFlowProvider.notifier)
        .setInventoryGenesisStatus(InventoryGenesisStatus.completed);
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.firstProof);
  }

  void _skip() {
    ref
        .read(onboardingFlowProvider.notifier)
        .setInventoryGenesisStatus(InventoryGenesisStatus.skipped);
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.firstProof);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 6,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PremiumStageHeader(
              title: 'Werfen wir einen Blick in deine Küche.',
              subtitle:
                  _addedCount == 0
                      ? 'Füge die ersten Artikel hinzu, oder überspringe das.'
                      : '$_addedCount Artikel hinzugefügt.',
              onBack:
                  () =>
                      ref
                          .read(premiumOnboardingStageProvider.notifier)
                          .goBack(),
            ),
            // The SAME Kitchen Audit voice/text flow used in Kitchen itself
            // (mic → transcribe → editable candidates → explicit confirm) —
            // no separate recorder or extraction path lives here.
            OutlinedButton.icon(
              key: const ValueKey('genesis-voice-button'),
              onPressed:
                  () => showKitchenAuditSheet(
                    context,
                    onItemsSaved: (count) {
                      if (mounted) setState(() => _addedCount += count);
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
                    label: Text('${item.emoji} ${item.label}'),
                    onPressed: () => _nameController.text = item.label,
                  ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Artikel'),
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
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
                    controller: _unitController,
                    decoration: const InputDecoration(labelText: 'Einheit'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _priceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Preis (€)'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _pickExpiry,
                    child: Text(
                      'MHD: ${_expiry.day}.${_expiry.month}.${_expiry.year}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            FilledButton(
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
            if (_error != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.error,
                ),
              ),
            ],
            const SizedBox(height: Spacing.lg),
            if (_addedCount > 0)
              FilledButton.tonal(
                onPressed: _finish,
                child: const Text('Fertig'),
              ),
            const SizedBox(height: Spacing.sm),
            TextButton(onPressed: _skip, child: const Text('Später')),
          ],
        ),
      ),
    );
  }
}

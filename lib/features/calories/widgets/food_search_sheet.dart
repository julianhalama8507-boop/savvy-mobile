import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../data/food_catalog_repository.dart';
import '../models/food_search_models.dart';
import '../state/calories_controller.dart';
import '../state/food_search_controller.dart';
import 'manual_log_sheet.dart';

/// The primary "Food hinzufügen" flow (SPEC-015C): search a real food via
/// USDA, pick a result, enter a quantity, preview, log. A full-screen route
/// (not a bottom sheet) — the same choice [showScanLogSheet] already makes,
/// since a search field + result list needs more room than a sheet gives.
///
/// Strictly in this order, never collapsed: search → select → (fetch
/// authoritative detail) → quantity → preview → log. The preview is always
/// non-authoritative — see [_QuantityView]'s docstring — submit only ever
/// sends `provider`/`external_id`/`quantity` (the hard source-of-truth
/// rule), never a client-computed kcal/macro figure.
Future<void> showFoodSearchSheet(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _FoodSearchFlow()),
  );
}

enum _FlowStage { searching, fetchingDetail, detailFailed, quantity }

class _FoodSearchFlow extends ConsumerStatefulWidget {
  const _FoodSearchFlow();

  @override
  ConsumerState<_FoodSearchFlow> createState() => _FoodSearchFlowState();
}

class _FoodSearchFlowState extends ConsumerState<_FoodSearchFlow> {
  _FlowStage _stage = _FlowStage.searching;
  FoodDetail? _detail;
  String? _detailError;
  final _quantity = TextEditingController(text: '100');
  String? _quantityError;

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _selectResult(FoodSearchResult result) async {
    setState(() => _stage = _FlowStage.fetchingDetail);
    try {
      final detail = await ref.read(foodCatalogRepositoryProvider).getDetail(
            ref.read(activeWorkspaceIdProvider),
            result.provider,
            result.externalId,
          );
      if (!mounted) return;
      if (!detail.isLoggable) {
        setState(() {
          _stage = _FlowStage.detailFailed;
          _detailError = 'Für dieses Lebensmittel liegen keine vollständigen '
              'Nährwerte vor.';
        });
        return;
      }
      setState(() {
        _detail = detail;
        _stage = _FlowStage.quantity;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _FlowStage.detailFailed;
        _detailError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _FlowStage.detailFailed;
        _detailError = 'Details konnten nicht geladen werden: $e';
      });
    }
  }

  void _backToSearch() {
    setState(() {
      _stage = _FlowStage.searching;
      _detail = null;
      _detailError = null;
      _quantityError = null;
    });
  }

  double? _parseGrams() {
    final trimmed = _quantity.text.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  Future<void> _submit() async {
    final detail = _detail;
    if (detail == null) return;
    final grams = _parseGrams();
    if (grams == null || grams <= 0) {
      setState(() => _quantityError = 'Bitte eine gültige Menge in Gramm eingeben.');
      return;
    }
    setState(() => _quantityError = null);

    final ok = await ref.read(caloriesUiControllerProvider.notifier).submitFromFood(
          LogFromFoodRequest(
            provider: detail.provider,
            externalId: detail.externalId,
            quantityValue: grams,
          ),
        );
    if (!mounted) return;
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Lebensmittel suchen'),
        leading: _stage == _FlowStage.quantity || _stage == _FlowStage.detailFailed
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _backToSearch,
              )
            : null,
      ),
      body: switch (_stage) {
        _FlowStage.searching => _SearchView(onSelect: _selectResult),
        _FlowStage.fetchingDetail => const _FetchingDetailView(),
        _FlowStage.detailFailed => _DetailFailedView(
            message: _detailError ?? 'Unbekannter Fehler.',
            onBack: _backToSearch,
          ),
        _FlowStage.quantity => _QuantityView(
            detail: _detail!,
            quantityController: _quantity,
            error: _quantityError,
            onSubmit: _submit,
          ),
      },
    );
  }
}

class _SearchView extends ConsumerStatefulWidget {
  const _SearchView({required this.onSelect});

  final ValueChanged<FoodSearchResult> onSelect;

  @override
  ConsumerState<_SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends ConsumerState<_SearchView> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(foodSearchControllerProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: TextField(
            controller: _query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: (value) =>
                ref.read(foodSearchControllerProvider.notifier).onQueryChanged(value),
            decoration: InputDecoration(
              hintText: 'z. B. Banane',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _query.clear();
                        ref.read(foodSearchControllerProvider.notifier).onQueryChanged('');
                      },
                    ),
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        Expanded(child: _ResultsArea(search: search, onSelect: widget.onSelect)),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
            child: TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                showManualLogSheet(context);
              },
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('Manuell eintragen'),
            ),
          ),
        ),
      ],
    );
  }
}

class _ResultsArea extends StatelessWidget {
  const _ResultsArea({required this.search, required this.onSelect});

  final FoodSearchState search;
  final ValueChanged<FoodSearchResult> onSelect;

  @override
  Widget build(BuildContext context) {
    return switch (search.status) {
      FoodSearchStatus.idle => _CenteredHint(
          icon: Icons.restaurant_menu_rounded,
          message: 'Mindestens $minFoodSearchQueryLength Zeichen eingeben, '
              'um echte Lebensmittel zu durchsuchen.',
        ),
      FoodSearchStatus.loading => const Center(child: CircularProgressIndicator()),
      FoodSearchStatus.noMatch => const _CenteredHint(
          icon: Icons.search_off_rounded,
          message: 'Keine Treffer gefunden.',
        ),
      FoodSearchStatus.unavailable => _CenteredHint(
          icon: Icons.cloud_off_rounded,
          message: 'Lebensmittelsuche derzeit nicht erreichbar.\n'
              'Bitte später erneut versuchen oder manuell eintragen.',
        ),
      FoodSearchStatus.error => _CenteredHint(
          icon: Icons.error_outline_rounded,
          message: search.errorMessage ?? 'Suche fehlgeschlagen.',
        ),
      FoodSearchStatus.data => ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
          itemCount: search.results.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final result = search.results[index];
            return _FoodResultTile(result: result, onTap: () => onSelect(result));
          },
        ),
    };
  }
}

class _FoodResultTile extends StatelessWidget {
  const _FoodResultTile({required this.result, required this.onTap});

  final FoodSearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loggable = result.isLoggable;

    return ListTile(
      enabled: loggable,
      onTap: loggable ? onTap : null,
      title: Text(result.name),
      subtitle: Text(
        loggable
            ? (result.brand != null
                ? '${result.brand} · ${result.kcal?.toStringAsFixed(0)} kcal/100g'
                : '${result.kcal?.toStringAsFixed(0)} kcal/100g')
            : 'Keine vollständigen Nährwerte verfügbar',
        style: loggable
            ? null
            : theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      ),
      trailing: loggable ? const Icon(Icons.chevron_right_rounded) : null,
    );
  }
}

class _CenteredHint extends StatelessWidget {
  const _CenteredHint({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.textMuted),
            const SizedBox(height: Spacing.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FetchingDetailView extends StatelessWidget {
  const _FetchingDetailView();

  @override
  Widget build(BuildContext context) {
    return const Center(child: CircularProgressIndicator());
  }
}

class _DetailFailedView extends StatelessWidget {
  const _DetailFailedView({required this.message, required this.onBack});

  final String message;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 40, color: AppColors.error),
            const SizedBox(height: Spacing.md),
            Text(message, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
            const SizedBox(height: Spacing.lg),
            OutlinedButton(onPressed: onBack, child: const Text('Zurück zur Suche')),
          ],
        ),
      ),
    );
  }
}

/// The quantity/preview step. The kcal/macro figures shown here are
/// computed locally from [detail] purely for display — they are NEVER part
/// of the submit request (see [LogFromFoodRequest]). If the backend's fresh
/// resolution at submit time differs (provider data changed between this
/// screen and submit), the backend's persisted result wins outright; there
/// is no client-side reconciliation here, only a fresh read of the created
/// entry afterwards via the normal log-list refresh.
class _QuantityView extends ConsumerWidget {
  const _QuantityView({
    required this.detail,
    required this.quantityController,
    required this.error,
    required this.onSubmit,
  });

  final FoodDetail detail;
  final TextEditingController quantityController;
  final String? error;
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
            Text(detail.name, style: theme.textTheme.titleLarge),
            if (detail.brand != null) ...[
              const SizedBox(height: Spacing.xs),
              Text(detail.brand!,
                  style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted)),
            ],
            const SizedBox(height: Spacing.lg),
            TextField(
              controller: quantityController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Menge (g)'),
            ),
            const SizedBox(height: Spacing.lg),
            // TextEditingController is itself a Listenable — rebuilding just
            // the preview on every keystroke via AnimatedBuilder avoids any
            // manual setState/markNeedsBuild wiring.
            AnimatedBuilder(
              animation: quantityController,
              builder: (context, _) =>
                  _PreviewCard(detail: detail, quantityText: quantityController.text),
            ),
            if (displayError != null) ...[
              const SizedBox(height: Spacing.md),
              Text(displayError,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ],
            const SizedBox(height: Spacing.xl),
            SizedBox(
              width: double.infinity,
              child: AnimatedSwitcher(
                duration: Motion.fast,
                child: FilledButton(
                  key: ValueKey(ui.isSubmitting),
                  onPressed: ui.isSubmitting ? null : onSubmit,
                  child: ui.isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Loggen'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.detail, required this.quantityText});

  final FoodDetail detail;
  final String quantityText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final grams = double.tryParse(quantityText.trim().replaceAll(',', '.'));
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
              _PreviewStat(label: 'kcal', value: scaled(detail.kcal)),
              _PreviewStat(label: 'Protein', value: '${scaled(detail.proteinG)} g'),
              _PreviewStat(label: 'Carbs', value: '${scaled(detail.carbsG)} g'),
              _PreviewStat(label: 'Fett', value: '${scaled(detail.fatG)} g'),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewStat extends StatelessWidget {
  const _PreviewStat({required this.label, required this.value});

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

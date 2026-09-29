import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/state/session_controller.dart';
import '../data/recipes_repository.dart';
import '../models/recipe_models.dart';
import '../state/recipes_controller.dart';

/// POL-57 P1A — browse the static, first-party starter recipe catalog and
/// import any entry into this workspace's real Recipe list. Read-only
/// until the user explicitly taps "Übernehmen" — nothing here is ever
/// persisted just by browsing.
Future<void> showStarterCatalogSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => const _StarterCatalogSheet(),
  );
}

class _StarterCatalogSheet extends ConsumerStatefulWidget {
  const _StarterCatalogSheet();

  @override
  ConsumerState<_StarterCatalogSheet> createState() =>
      _StarterCatalogSheetState();
}

class _StarterCatalogSheetState extends ConsumerState<_StarterCatalogSheet> {
  String? _dietary;
  List<StarterRecipe>? _entries;
  String? _error;
  bool _loading = true;
  final Set<String> _importing = {};
  final Set<String> _imported = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await ref
          .read(recipesRepositoryProvider)
          .fetchStarterCatalog(
            ref.read(activeWorkspaceIdProvider),
            dietary: _dietary,
          );
      if (!mounted) return;
      setState(() => _entries = entries);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Katalog konnte nicht geladen werden.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _import(StarterRecipe entry) async {
    setState(() => _importing.add(entry.key));
    try {
      await ref.read(recipesControllerProvider.notifier).importStarterRecipe(entry.key);
      if (!mounted) return;
      setState(() => _imported.add(entry.key));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Rezept konnte nicht übernommen werden.';
      });
    } finally {
      if (mounted) setState(() => _importing.remove(entry.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rezept-Katalog', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Fertige Rezepte direkt übernehmen — du kannst sie danach wie '
              'jedes andere Rezept bearbeiten.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                _DietaryChip(
                  label: 'Alle',
                  selected: _dietary == null,
                  onTap: () => setState(() {
                    _dietary = null;
                    _load();
                  }),
                ),
                _DietaryChip(
                  label: 'Vegetarisch',
                  selected: _dietary == 'vegetarian',
                  onTap: () => setState(() {
                    _dietary = 'vegetarian';
                    _load();
                  }),
                ),
                _DietaryChip(
                  label: 'Vegan',
                  selected: _dietary == 'vegan',
                  onTap: () => setState(() {
                    _dietary = 'vegan';
                    _load();
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_error != null) ...[
              Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
              const SizedBox(height: 8),
            ],
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _entries?.length ?? 0,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final entry = _entries![index];
                        return _StarterRecipeRow(
                          entry: entry,
                          importing: _importing.contains(entry.key),
                          imported: _imported.contains(entry.key),
                          onImport: () => _import(entry),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DietaryChip extends StatelessWidget {
  const _DietaryChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(label: Text(label), selected: selected, onSelected: (_) => onTap());
  }
}

class _StarterRecipeRow extends StatelessWidget {
  const _StarterRecipeRow({
    required this.entry,
    required this.importing,
    required this.imported,
    required this.onImport,
  });

  final StarterRecipe entry;
  final bool importing;
  final bool imported;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.name, style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  entry.ingredients.map((i) => i.displayName).join(', '),
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.defaultKcal.toStringAsFixed(0)} kcal · '
                  '${entry.servings} Portionen'
                  '${entry.dietaryTag != null ? ' · ${_dietaryLabel(entry.dietaryTag!)}' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (imported)
            const Icon(Icons.check_circle_rounded, color: AppColors.success)
          else
            FilledButton.tonal(
              onPressed: importing ? null : onImport,
              child: importing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Übernehmen'),
            ),
        ],
      ),
    );
  }

  static String _dietaryLabel(String tag) =>
      tag == 'vegan' ? 'Vegan' : (tag == 'vegetarian' ? 'Vegetarisch' : tag);
}

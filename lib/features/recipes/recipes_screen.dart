import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/nested_navigation.dart';
import '../../core/design/spacing.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../meals/widgets/weekly_planner_sheet.dart';
import 'models/protein_resolution.dart';
import 'models/recipe_models.dart';
import 'models/recipe_search.dart';
import 'state/recipes_controller.dart';
import 'widgets/protein_gap_panel.dart';
import 'widgets/recipe_import_sheet.dart';
import 'widgets/starter_catalog_sheet.dart';

/// SPEC-012A · The minimum usable Recipe UI: create a recipe with
/// ingredients, edit/delete it, and plan a meal from it (linking
/// `MealPlanItem.recipe_id`). Deliberately not a recipe browser/editor —
/// no images, no steps, no discovery — just enough to make the SPEC-012
/// backend foundation reachable from the app.
///
/// SPEC-016C: [highlightRecipeId], when given (the Today "REZEPT-IDEE"
/// card's CTA passes the suggested recipe's id), scrolls that card into
/// view and gives it a distinct border once the list has loaded — purely
/// a "help the user find it" affordance. It never auto-opens the plan
/// sheet and never mutates anything; the user still taps the card
/// themselves, same as browsing here directly.
///
/// POL-57 protein-gap resolution: [proteinGap], when given (the Today
/// "NÄHRWERT" card's "Passendes Meal finden" CTA passes the backend's own
/// `remaining_protein_g`), puts a [ProteinGapPanel] on top — one concrete,
/// deterministically chosen meal from real nutrition snapshots. Purely
/// navigation-level: it never imports, plans or logs anything by itself.
class RecipesScreen extends ConsumerStatefulWidget {
  const RecipesScreen({super.key, this.highlightRecipeId, this.proteinGap});

  final String? highlightRecipeId;
  final ProteinGapContext? proteinGap;

  @override
  ConsumerState<RecipesScreen> createState() => _RecipesScreenState();
}

class _RecipesScreenState extends ConsumerState<RecipesScreen> {
  final GlobalKey _highlightedCardKey = GlobalKey();
  final TextEditingController _searchController = TextEditingController();
  bool _didScrollToHighlight = false;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  /// Schedules a post-frame check rather than acting mid-build: the
  /// highlighted card's [GlobalKey] only has a `currentContext` once
  /// `ListView.builder` has actually laid out that item, which happens
  /// after this frame renders, not during `build()` itself. Best-effort —
  /// a recipe far outside the list's initial render/cache range may not
  /// have a context yet on the first attempted frame; nothing breaks if
  /// so, the card still renders with its highlight border once scrolled
  /// to manually, this only skips the automatic scroll-into-view.
  void _maybeScrollToHighlight() {
    if (_didScrollToHighlight || widget.highlightRecipeId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _didScrollToHighlight) return;
      final highlightContext = _highlightedCardKey.currentContext;
      if (highlightContext == null) return;
      _didScrollToHighlight = true;
      Scrollable.ensureVisible(
        highlightContext,
        duration: const Duration(milliseconds: 300),
        alignment: 0.1,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final recipes = ref.watch(recipesControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Rezepte'),
        actions: [
          IconButton(
            tooltip: 'Rezept-Katalog',
            icon: const Icon(Icons.menu_book_rounded),
            onPressed: () => showStarterCatalogSheet(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openRecipeEditor(context, ref),
        child: const Icon(Icons.add_rounded),
      ),
      body: AsyncView<List<Recipe>>(
        value: recipes,
        onRetry: () => ref.read(recipesControllerProvider.notifier).refresh(),
        builder: (context, data) {
          final filtered = filterRecipes(data, _query);
          final gap = widget.proteinGap;
          if (filtered.isNotEmpty) _maybeScrollToHighlight();
          // One scrolling list (the protein-gap panel, when present, scrolls
          // with the content rather than squeezing it on small phones).
          return RefreshIndicator(
            onRefresh: () =>
                ref.read(recipesControllerProvider.notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                if (gap != null)
                  ProteinGapPanel(
                    gap: gap,
                    saved: data,
                    onPlanSaved: (recipe) =>
                        _openPlanMealSheet(context, ref, recipe),
                    onImportStarter: _importAndPlan,
                    onLogMeal: _logMeal,
                    onPlanWeek: () => showWeeklyPlannerSheet(context),
                    onBackToToday: () => Navigator.of(context).maybePop(),
                  ),
                _RecipesHeader(
                  controller: _searchController,
                  onQueryChanged: (value) => setState(() => _query = value),
                  onClear: _clearSearch,
                  onCatalog: () => showStarterCatalogSheet(context),
                  onImport: () => showRecipeImportSheet(
                    context,
                    onManual: () => _openRecipeEditor(context, ref),
                  ),
                ),
                ..._listChildren(context, data, filtered),
              ],
            ),
          );
        },
      ),
    );
  }

  /// "Übernehmen & einplanen": an explicit tap that imports the starter
  /// entry through the existing idempotent import and then opens the
  /// existing plan-a-meal sheet — where planning still needs its own
  /// explicit "Einplanen".
  Future<void> _importAndPlan(StarterRecipe starter) async {
    try {
      final recipe = await ref
          .read(recipesControllerProvider.notifier)
          .importStarterRecipe(starter.key);
      if (!mounted) return;
      if (recipe.hasNutrition) {
        await _openPlanMealSheet(context, ref, recipe);
      } else {
        await _openRecipeEditor(context, ref, recipe: recipe);
      }
    } catch (e) {
      if (mounted) _showError(context, e);
    }
  }

  /// Swap this route for the nested Nutrition screen to log what was eaten;
  /// Back from there returns to the Dashboard.
  void _logMeal() {
    replaceWithNutritionScreen<void, void>(context);
  }

  List<Widget> _listChildren(
    BuildContext context,
    List<Recipe> all,
    List<Recipe> filtered,
  ) {
    if (all.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.all(Spacing.xxl),
          child: Text(
            'Noch keine Rezepte. Mit + ein Rezept mit Zutaten anlegen, '
            'ein Rezept importieren oder eins aus dem Rezept-Katalog '
            'übernehmen.',
            textAlign: TextAlign.center,
          ),
        ),
      ];
    }
    if (filtered.isEmpty) {
      // An explicit "nothing matched" state — never a blank list that
      // could be mistaken for a failed load.
      return [
        Padding(
          key: const ValueKey('recipes-search-empty'),
          padding: const EdgeInsets.all(Spacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.search_off_rounded,
                  size: 36, color: AppColors.textMuted),
              const SizedBox(height: Spacing.sm),
              Text(
                'Keines deiner Rezepte passt zu „${_query.trim()}“.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Spacing.sm),
              TextButton(
                onPressed: _clearSearch,
                child: const Text('Suche zurücksetzen'),
              ),
              TextButton(
                onPressed: () => showStarterCatalogSheet(context),
                child: const Text('Im Rezept-Katalog suchen'),
              ),
            ],
          ),
        ),
      ];
    }
    final searching = _query.trim().isNotEmpty;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(
            Spacing.pageGutter, Spacing.xs, Spacing.pageGutter, Spacing.sm),
        child: Text(
          searching
              ? 'MEINE REZEPTE · ${filtered.length} von ${all.length}'
              : 'MEINE REZEPTE · ${all.length}',
          key: const ValueKey('recipes-section-mine'),
          style: Theme.of(context)
              .textTheme
              .labelMedium
              ?.copyWith(color: AppColors.textMuted),
        ),
      ),
      for (final recipe in filtered)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.pageGutter),
          child: _RecipeCard(
            key: recipe.id == widget.highlightRecipeId
                ? _highlightedCardKey
                : null,
            recipe: recipe,
            highlighted: recipe.id == widget.highlightRecipeId,
          ),
        ),
    ];
  }
}

/// Search field plus the two clearly separate ways to get more recipes: the
/// first-party "Rezept-Katalog" and importing pasted text.
class _RecipesHeader extends StatelessWidget {
  const _RecipesHeader({
    required this.controller,
    required this.onQueryChanged,
    required this.onClear,
    required this.onCatalog,
    required this.onImport,
  });

  final TextEditingController controller;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClear;
  final VoidCallback onCatalog;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Spacing.pageGutter, Spacing.md, Spacing.pageGutter, Spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('recipes-search-field'),
            controller: controller,
            onChanged: onQueryChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Meine Rezepte durchsuchen (Name oder Zutat)',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Suche zurücksetzen',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: onClear,
                    ),
            ),
          ),
          const SizedBox(height: Spacing.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('recipes-open-catalog'),
                  onPressed: onCatalog,
                  icon: const Icon(Icons.menu_book_rounded, size: 18),
                  label: const Text('Rezept-Katalog'),
                ),
              ),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('recipes-open-import'),
                  onPressed: onImport,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('Rezept importieren'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecipeCard extends ConsumerWidget {
  const _RecipeCard({super.key, required this.recipe, this.highlighted = false});

  final Recipe recipe;
  final bool highlighted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.only(bottom: Spacing.md),
      shape: highlighted
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: AppColors.accent, width: 2),
            )
          : null,
      child: Padding(
        padding: Spacing.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(recipe.name,
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                PopupMenuButton<String>(
                  key: Key('recipe-menu-${recipe.id}'),
                  onSelected: (action) {
                    if (action == 'edit') {
                      _openRecipeEditor(context, ref, recipe: recipe);
                    } else if (action == 'delete') {
                      _confirmDelete(context, ref, recipe);
                    } else if (action == 'reset') {
                      _confirmReset(context, ref, recipe);
                    }
                  },
                  // A POLAWARE recipe is never deleted or changed for everyone:
                  // editing it creates the user's own version, which can be
                  // reset to the original.
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(
                        recipe.isGlobal && !recipe.isUserVariant
                            ? 'Für mich anpassen'
                            : 'Bearbeiten',
                      ),
                    ),
                    if (recipe.isUserVariant)
                      const PopupMenuItem(
                        value: 'reset',
                        child: Text('Original wiederherstellen'),
                      ),
                    if (recipe.canDelete)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Löschen'),
                      ),
                  ],
                ),
              ],
            ),
            if (recipe.isUserVariant || recipe.isGlobal)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.xs),
                child: Row(
                  key: Key('recipe-origin-${recipe.id}'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      recipe.isUserVariant
                          ? Icons.person_rounded
                          : Icons.verified_rounded,
                      size: 14,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      recipe.isUserVariant
                          ? 'Deine Version'
                          : 'POLAWARE Rezept',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: Spacing.xs),
            if (recipe.ingredients.isEmpty)
              const Text('Keine Zutaten hinterlegt.',
                  style: TextStyle(color: AppColors.textMuted))
            else
              Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  for (final i in recipe.ingredients)
                    Chip(
                      // A spice is listed by name only (backend decision).
                      label: Text(
                        i.showQuantity
                            ? '${i.displayName} · ${_formatQty(i.quantity)} ${i.unit}'
                            : i.displayName,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            const SizedBox(height: Spacing.sm),
            if (!recipe.hasNutrition)
              const Padding(
                padding: EdgeInsets.only(bottom: Spacing.xs),
                child: Text(
                  'Keine Nährwerte hinterlegt — zum Einplanen zuerst ergänzen.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => recipe.hasNutrition
                    ? _openPlanMealSheet(context, ref, recipe)
                    : _openRecipeEditor(context, ref, recipe: recipe),
                icon: Icon(
                  recipe.hasNutrition
                      ? Icons.event_available_rounded
                      : Icons.info_outline_rounded,
                  size: 18,
                ),
                label: Text(recipe.hasNutrition
                    ? 'Für Mahlzeit einplanen'
                    : 'Nährwerte ergänzen'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatQty(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  Future<void> _confirmReset(
      BuildContext context, WidgetRef ref, Recipe recipe) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Original wiederherstellen?'),
        content: Text(
          'Deine Änderungen an "${recipe.name}" werden verworfen. Du siehst '
          'danach wieder das POLAWARE Rezept.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen')),
          FilledButton(
              key: const Key('recipe-reset-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Wiederherstellen')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(recipesControllerProvider.notifier)
          .resetRecipeVariant(recipe);
    } catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, Recipe recipe) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rezept löschen?'),
        content: Text('"${recipe.name}" wird endgültig entfernt.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Löschen')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(recipesControllerProvider.notifier).deleteRecipe(recipe);
    } catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }
}

void _showError(BuildContext context, Object error) {
  final message =
      error is ApiException ? error.message : 'Aktion fehlgeschlagen.';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Opens the create/edit sheet — a name field plus dynamic ingredient rows
/// (display name, quantity, unit). `product_key` is never collected here:
/// the server always derives it.
Future<void> _openRecipeEditor(
  BuildContext context,
  WidgetRef ref, {
  Recipe? recipe,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _RecipeEditorSheet(recipe: recipe),
  );
}

class _RecipeEditorSheet extends ConsumerStatefulWidget {
  const _RecipeEditorSheet({this.recipe});

  final Recipe? recipe;

  @override
  ConsumerState<_RecipeEditorSheet> createState() =>
      _RecipeEditorSheetState();
}

class _IngredientRow {
  _IngredientRow({String? name, double? quantity, String? unit})
      : nameController = TextEditingController(text: name ?? ''),
        quantityController =
            TextEditingController(text: quantity == null ? '' : '$quantity'),
        unitController = TextEditingController(text: unit ?? 'g');

  final TextEditingController nameController;
  final TextEditingController quantityController;
  final TextEditingController unitController;
}

class _RecipeEditorSheetState extends ConsumerState<_RecipeEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _servingsController;
  late final TextEditingController _kcalController;
  late final TextEditingController _proteinController;
  late final TextEditingController _carbsController;
  late final TextEditingController _fatController;
  final List<_IngredientRow> _rows = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.recipe?.name ?? '');
    _servingsController = TextEditingController(
        text: widget.recipe?.servings.toString() ?? '');
    _kcalController = TextEditingController(
        text: widget.recipe?.defaultKcal?.toString() ?? '');
    _proteinController = TextEditingController(
        text: widget.recipe?.defaultProteinG?.toString() ?? '');
    _carbsController = TextEditingController(
        text: widget.recipe?.defaultCarbsG?.toString() ?? '');
    _fatController = TextEditingController(
        text: widget.recipe?.defaultFatG?.toString() ?? '');
    final existing = widget.recipe?.ingredients ?? const [];
    if (existing.isEmpty) {
      _rows.add(_IngredientRow());
    } else {
      for (final i in existing) {
        _rows.add(_IngredientRow(
            name: i.displayName, quantity: i.quantity, unit: i.unit));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.recipe != null;
    return Padding(
      padding: EdgeInsets.only(
        left: Spacing.lg,
        right: Spacing.lg,
        top: Spacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + Spacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(isEdit ? 'Rezept bearbeiten' : 'Neues Rezept',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: Spacing.lg),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: Spacing.lg),
            TextField(
              controller: _servingsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Portionen',
                helperText: 'Wie viele Portionen ergibt dieses Rezept?',
              ),
            ),
            const SizedBox(height: Spacing.lg),
            Text('Zutaten (für das komplette Rezept)',
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: Spacing.sm),
            for (var i = 0; i < _rows.length; i++) _ingredientRow(i),
            TextButton.icon(
              onPressed: () => setState(() => _rows.add(_IngredientRow())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Zutat hinzufügen'),
            ),
            const SizedBox(height: Spacing.lg),
            Text('Nährwerte pro Portion (optional)',
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: Spacing.xs),
            const Text(
              'Für EINE Portion, nicht für das ganze Rezept. Alle vier '
              'Felder zusammen ausfüllen, oder leer lassen — ohne '
              'Nährwerte kann dieses Rezept noch nicht als Mahlzeit '
              'eingeplant werden.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _kcalController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'kcal'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: TextField(
                    controller: _proteinController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Protein g'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _carbsController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Carbs g'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: TextField(
                    controller: _fatController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Fett g'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(isEdit ? 'Speichern' : 'Anlegen'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ingredientRow(int index) {
    final row = _rows[index];
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: row.nameController,
              decoration: const InputDecoration(labelText: 'Zutat'),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 2,
            child: TextField(
              controller: row.quantityController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Menge'),
            ),
          ),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 2,
            child: TextField(
              controller: row.unitController,
              decoration: const InputDecoration(labelText: 'Einheit'),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: _rows.length == 1
                ? null
                : () => setState(() => _rows.removeAt(index)),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      _showError(context, ApiException(message: 'Bitte einen Namen eingeben.'));
      return;
    }
    final servings = int.tryParse(_servingsController.text.trim());
    if (servings == null || servings <= 0) {
      _showError(
        context,
        ApiException(message: 'Bitte eine positive Anzahl Portionen angeben.'),
      );
      return;
    }
    final ingredients = <RecipeIngredientDraft>[];
    for (final row in _rows) {
      final displayName = row.nameController.text.trim();
      if (displayName.isEmpty) continue;
      final quantity = double.tryParse(
          row.quantityController.text.trim().replaceAll(',', '.'));
      final unit = row.unitController.text.trim();
      if (quantity == null || quantity <= 0 || unit.isEmpty) {
        _showError(
          context,
          ApiException(
              message:
                  'Menge und Einheit für "$displayName" müssen gültig sein.'),
        );
        return;
      }
      ingredients.add(RecipeIngredientDraft(
          displayName: displayName, quantity: quantity, unit: unit));
    }

    final nutritionTexts = [
      _kcalController.text.trim(),
      _proteinController.text.trim(),
      _carbsController.text.trim(),
      _fatController.text.trim(),
    ];
    final anyNutritionFilled = nutritionTexts.any((t) => t.isNotEmpty);
    final allNutritionFilled = nutritionTexts.every((t) => t.isNotEmpty);
    if (anyNutritionFilled && !allNutritionFilled) {
      _showError(
        context,
        ApiException(
            message:
                'Bitte alle vier Nährwertfelder ausfüllen oder alle leer lassen.'),
      );
      return;
    }
    RecipeNutritionDraft? nutrition;
    if (allNutritionFilled) {
      final kcal = double.tryParse(nutritionTexts[0].replaceAll(',', '.'));
      final protein = double.tryParse(nutritionTexts[1].replaceAll(',', '.'));
      final carbs = double.tryParse(nutritionTexts[2].replaceAll(',', '.'));
      final fat = double.tryParse(nutritionTexts[3].replaceAll(',', '.'));
      if (kcal == null || protein == null || carbs == null || fat == null) {
        _showError(
          context,
          ApiException(message: 'Nährwerte müssen gültige Zahlen sein.'),
        );
        return;
      }
      nutrition = RecipeNutritionDraft(
          kcal: kcal, proteinG: protein, carbsG: carbs, fatG: fat);
    }

    setState(() => _saving = true);
    try {
      final notifier = ref.read(recipesControllerProvider.notifier);
      if (widget.recipe == null) {
        await notifier.createRecipe(name, servings, ingredients,
            nutrition: nutrition);
      } else {
        await notifier.updateRecipe(widget.recipe!,
            name: name,
            servings: servings,
            ingredients: ingredients,
            nutrition: nutrition);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

/// Opens the "plan a meal from this recipe" sheet — date, slot, and the
/// meal's own nutrition contribution.
///
/// SPEC-012 correction round: nutrition is PREFILLED from the recipe's own
/// trusted snapshot ([Recipe.hasNutrition]), never asked for from nothing —
/// the caller ([_RecipeCard]) only reaches this sheet when that snapshot
/// exists; a recipe without one instead routes to "Nährwerte ergänzen".
/// The fields stay editable so a genuinely different portion that day can
/// be reflected, but they always start from a real number, never a blank
/// the user has to invent or a fabricated zero.
Future<void> _openPlanMealSheet(
    BuildContext context, WidgetRef ref, Recipe recipe) {
  assert(recipe.hasNutrition, 'plan sheet requires a recipe nutrition snapshot');
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _PlanMealSheet(recipe: recipe),
  );
}

const _slots = [
  ('breakfast', 'Frühstück'),
  ('lunch', 'Mittagessen'),
  ('dinner', 'Abendessen'),
  ('snack', 'Snack'),
];

class _PlanMealSheet extends ConsumerStatefulWidget {
  const _PlanMealSheet({required this.recipe});

  final Recipe recipe;

  @override
  ConsumerState<_PlanMealSheet> createState() => _PlanMealSheetState();
}

class _PlanMealSheetState extends ConsumerState<_PlanMealSheet> {
  DateTime _date = DateTime.now();
  String _slot = 'dinner';
  late final TextEditingController _servingsController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Default to 1 planned serving — a sensible, explicit starting point
    // (SPEC-012 correction round); the household has no other truthful
    // signal (e.g. "how many people are eating") to prefer instead.
    _servingsController = TextEditingController(text: '1');
  }

  /// Servings actually parsed from the field right now, or null while the
  /// user is mid-edit / has entered something invalid — used to drive the
  /// live preview below. This is DISPLAY CONVENIENCE ONLY: it mirrors the
  /// exact same `recipe.defaultX * servings` multiplication the backend
  /// performs canonically at save time (see repository docstring) — it
  /// never becomes the source of truth for what gets persisted.
  int? get _parsedServings {
    final value = int.tryParse(_servingsController.text.trim());
    return (value != null && value > 0) ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: Spacing.lg,
        right: Spacing.lg,
        top: Spacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + Spacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('"${widget.recipe.name}" einplanen',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: Spacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                        '${_date.day}.${_date.month}.${_date.year}'),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _slot,
                    items: [
                      for (final s in _slots)
                        DropdownMenuItem(value: s.$1, child: Text(s.$2)),
                    ],
                    onChanged: (v) => setState(() => _slot = v ?? _slot),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Spacing.lg),
            TextField(
              controller: _servingsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Portionen',
                helperText: 'Wie viele Portionen dieses Rezepts isst du?',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: Spacing.lg),
            Text('Ergibt', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: Spacing.xs),
            const Text(
              'Berechnet aus den Nährwerten pro Portion des Rezepts — '
              'keine manuelle Eingabe nötig.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            const SizedBox(height: Spacing.sm),
            _NutritionPreview(recipe: widget.recipe, servings: _parsedServings),
            const SizedBox(height: Spacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Einplanen'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    final servings = _parsedServings;
    if (servings == null) {
      _showError(
        context,
        ApiException(message: 'Bitte eine positive Anzahl Portionen angeben.'),
      );
      return;
    }
    // Display-consistent preview only — the backend recomputes and is
    // canonical (see repository docstring). widget.recipe.hasNutrition is
    // guaranteed true here (see _openPlanMealSheet).
    final kcal = widget.recipe.defaultKcal! * servings;
    final protein = widget.recipe.defaultProteinG! * servings;
    final carbs = widget.recipe.defaultCarbsG! * servings;
    final fat = widget.recipe.defaultFatG! * servings;

    setState(() => _saving = true);
    try {
      await ref.read(recipesControllerProvider.notifier).planMealForRecipe(
            widget.recipe,
            date: _date,
            slot: _slot,
            servings: servings,
            kcal: kcal,
            proteinG: protein,
            carbsG: carbs,
            fatG: fat,
          );
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '"${widget.recipe.name}" für ${_date.day}.${_date.month}. eingeplant.')),
        );
      }
    } catch (e) {
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

/// Read-only "what will be planned" preview — [Recipe]'s per-serving
/// nutrition snapshot times [servings]. Pure display convenience (SPEC-012
/// correction round): the same simple multiplication the backend performs
/// canonically at save time, never a separate rule Flutter could drift
/// from. Shows a neutral placeholder while [servings] is null (empty/
/// invalid field) rather than a stale or fabricated number.
class _NutritionPreview extends StatelessWidget {
  const _NutritionPreview({required this.recipe, required this.servings});

  final Recipe recipe;
  final int? servings;

  @override
  Widget build(BuildContext context) {
    if (servings == null) {
      return const Text('Bitte eine gültige Portionenzahl angeben.',
          style: TextStyle(color: AppColors.textMuted));
    }
    final kcal = recipe.defaultKcal! * servings!;
    final protein = recipe.defaultProteinG! * servings!;
    final carbs = recipe.defaultCarbsG! * servings!;
    final fat = recipe.defaultFatG! * servings!;
    return Wrap(
      spacing: Spacing.sm,
      runSpacing: Spacing.xs,
      children: [
        Chip(label: Text('${_fmt(kcal)} kcal')),
        Chip(label: Text('${_fmt(protein)} g Protein')),
        Chip(label: Text('${_fmt(carbs)} g Carbs')),
        Chip(label: Text('${_fmt(fat)} g Fett')),
      ],
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
}

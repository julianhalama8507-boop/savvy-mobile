import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/nested_navigation.dart';
import '../../../core/theme/app_colors.dart';
import '../../calories/widgets/ai_log_sheet.dart';
import '../../meals/northstar/state/northstar_meal_controller.dart';
import '../../meals/northstar/widgets/meal_edit_sheet.dart';
import '../../purchases/widgets/barcode_capture_flow.dart';
import '../../purchases/widgets/purchase_capture_screen.dart';
import '../../shopping/state/northstar_shopping_controller.dart';
import '../../today/state/today_controller.dart';
import '../../voice/widgets/voice_capture_panel.dart';
import '../models/command_models.dart';
import '../state/command_controller.dart';

/// What the sheet asks its opener to do after it closed. The follow-up opens
/// from the opener's own context, so it is never tied to a disposed sheet.
sealed class _SheetExit {
  const _SheetExit();
}

class _OpenNutritionPreview extends _SheetExit {
  const _OpenNutritionPreview(this.transcript);
  final String transcript;
}

class _OpenKitchen extends _SheetExit {
  const _OpenKitchen();
}

class _OpenMealEdit extends _SheetExit {
  const _OpenMealEdit();
}

class _RefreshMeal extends _SheetExit {
  const _RefreshMeal();
}

class _CaptureReceipt extends _SheetExit {
  const _CaptureReceipt();
}

class _CaptureBarcode extends _SheetExit {
  const _CaptureBarcode();
}

/// Opens the universal command sheet and performs any follow-up navigation
/// after it closed (nutrition preview / inventory repair).
Future<void> showUniversalCommandSheet(BuildContext context) async {
  final exit = await showModalBottomSheet<_SheetExit>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const UniversalCommandSheet(),
  );
  if (exit == null || !context.mounted) return;
  switch (exit) {
    case _OpenNutritionPreview(:final transcript):
      await showAiLogSheet(context, initialTranscript: transcript);
    case _OpenKitchen():
      await openKitchenScreen<void>(context);
    case _OpenMealEdit():
      await showMealEditSheet(context);
    case _CaptureReceipt():
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const PurchaseCaptureScreen()),
      );
      if (context.mounted) await _refreshAfterCapture(context);
    case _CaptureBarcode():
      await startBarcodeCaptureFlow(context);
      if (context.mounted) await _refreshAfterCapture(context);
    case _RefreshMeal():
      // The same validated Refresh the meal card offers; the backend decides.
      await ProviderScope.containerOf(context)
          .read(northstarMealControllerProvider.notifier)
          .refreshMeal();
  }
}

/// Captured purchases are confirmed by the backend; afterwards only the
/// resident projections are re-read (never spun up).
Future<void> _refreshAfterCapture(BuildContext context) async {
  final container = ProviderScope.containerOf(context);
  try {
    if (container.exists(northstarShoppingControllerProvider)) {
      await container.read(northstarShoppingControllerProvider.notifier).refresh();
    }
    if (container.exists(todayControllerProvider)) {
      await container.read(todayControllerProvider.notifier).refresh();
    }
  } catch (_) {
    // Secondary refresh only: each controller surfaces its own error state.
  }
}

class UniversalCommandSheet extends ConsumerStatefulWidget {
  const UniversalCommandSheet({super.key});

  @override
  ConsumerState<UniversalCommandSheet> createState() =>
      _UniversalCommandSheetState();
}

class _UniversalCommandSheetState extends ConsumerState<UniversalCommandSheet> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submitText() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    ref
        .read(commandControllerProvider.notifier)
        .submit(text, source: CommandSource.text);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(commandControllerProvider);
    final controller = ref.read(commandControllerProvider.notifier);
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Was möchtest du tun?',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            VoiceCapturePanel(
              enabled: !state.busy,
              idleLabel: 'Sprich deinen Befehl',
              idleHint: 'Tippe zum Aufnehmen, tippe erneut zum Beenden.',
              onTranscript:
                  (t) => controller.submit(t, source: CommandSource.voice),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('universal-command-input'),
              controller: _input,
              enabled: !state.busy,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitText(),
              decoration: InputDecoration(
                hintText: 'Oder tippe einen Befehl …',
                suffixIcon: IconButton(
                  key: const Key('universal-command-send'),
                  tooltip: 'Senden',
                  icon: const Icon(Icons.send_rounded),
                  onPressed: state.busy ? null : _submitText,
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Camera / barcode capture: reviewable drafts only. Both flows end
            // in the existing purchase draft, which the user confirms line by
            // line; nothing is written from here.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('command-capture-receipt'),
                  onPressed: state.busy
                      ? null
                      : () => Navigator.of(context).pop(const _CaptureReceipt()),
                  icon: const Icon(Icons.receipt_long_rounded),
                  label: const Text('Beleg fotografieren'),
                ),
                OutlinedButton.icon(
                  key: const Key('command-capture-barcode'),
                  onPressed: state.busy
                      ? null
                      : () => Navigator.of(context).pop(const _CaptureBarcode()),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Barcode scannen'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _Outcome(
              state: state,
              onExecute: () => controller.execute(),
              onConfirm: () => controller.execute(userConfirmed: true),
              onCancel: controller.reset,
              onNutritionPreview: () {
                final transcript = state.transcript;
                if (transcript == null) return;
                Navigator.of(context).pop(_OpenNutritionPreview(transcript));
              },
              onOpenKitchen:
                  () => Navigator.of(context).pop(const _OpenKitchen()),
              onOpenMealEdit:
                  () => Navigator.of(context).pop(const _OpenMealEdit()),
              onRefreshMeal:
                  () => Navigator.of(context).pop(const _RefreshMeal()),
            ),
          ],
        ),
      ),
    );
  }
}

class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.state,
    required this.onExecute,
    required this.onConfirm,
    required this.onCancel,
    required this.onNutritionPreview,
    required this.onOpenKitchen,
    required this.onOpenMealEdit,
    required this.onRefreshMeal,
  });

  final CommandState state;
  final VoidCallback onExecute;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onNutritionPreview;
  final VoidCallback onOpenKitchen;
  final VoidCallback onOpenMealEdit;
  final VoidCallback onRefreshMeal;

  /// Plain-language reason a command could not be applied. The backend owns
  /// the decision; this only explains it. Unknown reasons stay generic.
  static String explain(String? reason) => switch (reason) {
        'missing_focused_meal' || 'focus_not_found' =>
          'Für diesen Befehl brauche ich ein geplantes Essen. Öffne es im Dashboard.',
        'ingredient_not_in_meal' => 'Diese Zutat ist in deinem Essen nicht enthalten.',
        'replacement_requires_validated_swap' =>
          'Den Tausch muss ich erst prüfen. Wähle ihn im Essen unter Bearbeiten.',
        'replacement_not_a_safe_candidate' =>
          'Dieser Ersatz passt nicht sicher zu deinem Essen und deinen Regeln.',
        'meal_change_requires_candidate' =>
          'Sag, welches Essen du stattdessen möchtest – oder lass dir etwas Neues vorschlagen.',
        'meal_change_no_matching_recipe' =>
          'Dazu habe ich kein passendes Rezept gefunden.',
        'inventory_repair_requires_review' =>
          'Vorratsänderungen prüfst du in der Küche, bevor etwas gespeichert wird.',
        'no_recipe_truth' => 'Für dieses Essen gibt es kein Rezept, das ich ablehnen könnte.',
        'derived_need_requires_meal_change' =>
          'Dieser Einkauf ergibt sich aus deinem Essen. Ändere das Essen statt der Liste.',
        'need_not_cancellable' => 'Dieser Einkauf lässt sich nicht entfernen.',
        'need_already_fulfilled' => 'Dieser Einkauf ist schon erledigt.',
        _ => 'Weitere Auswahl nötig',
      };

  static String describe(CommandIntent intent) {
    final name = intent.itemName;
    final amount = intent.amount;
    final qty =
        amount == null
            ? ''
            : ' ${amount == amount.roundToDouble() ? amount.toStringAsFixed(0) : amount}'
                '${intent.unit == null ? '' : ' ${intent.unit}'}';
    return switch (intent.intentType) {
      CommandIntentType.logSnack =>
        'Snack loggen${name == null ? '' : ': $name'}$qty',
      CommandIntentType.addShoppingItem =>
        'Zum Einkauf hinzufügen${name == null ? '' : ': $name'}$qty',
      CommandIntentType.removeShoppingItem =>
        'Vom Einkauf entfernen${name == null ? '' : ': $name'}',
      CommandIntentType.correctInventory =>
        'Vorrat korrigieren${name == null ? '' : ': $name'}$qty',
      CommandIntentType.replaceIngredient =>
        'Zutat ersetzen${intent.sourceIngredientName == null ? '' : ': ${intent.sourceIngredientName}'}'
            '${intent.replacementIngredientName == null ? '' : ' → ${intent.replacementIngredientName}'}',
      CommandIntentType.changeMeal => 'Mahlzeit ändern',
      CommandIntentType.rejectRecipe => 'Rezept ablehnen',
      CommandIntentType.setPreference =>
        'Vorliebe merken${intent.preferenceSubject == null ? '' : ': ${intent.preferenceSubject}'}',
      CommandIntentType.markMealDone => 'Mahlzeit als erledigt markieren',
      CommandIntentType.unsupported => 'Nicht unterstützt',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: AppColors.textMuted,
    );

    switch (state.phase) {
      case CommandPhase.idle:
        return const SizedBox.shrink();
      case CommandPhase.extracting:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text('Wird verstanden …', style: muted),
          ],
        );
      case CommandPhase.executing:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text('Wird ausgeführt …', style: muted),
          ],
        );
      case CommandPhase.unavailable:
        return Text(
          'Sprachbefehle sind gerade nicht verfügbar.',
          key: const Key('command-unavailable'),
          style: muted,
        );
      case CommandPhase.failed:
        return Text(
          state.errorMessage ?? 'Befehl fehlgeschlagen.',
          key: const Key('command-error'),
          style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.error),
        );
      case CommandPhase.prepared:
      case CommandPhase.executed:
        return _prepared(context, muted);
    }
  }

  Widget _prepared(BuildContext context, TextStyle? muted) {
    final theme = Theme.of(context);
    final prep = state.preparation!;
    final result = state.result;
    final children = <Widget>[];

    if (state.intent != null) {
      children.add(
        Text(
          describe(state.intent!),
          key: const Key('command-summary'),
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      children.add(const SizedBox(height: 8));
    }

    if (state.errorMessage != null) {
      children.add(
        Text(
          state.errorMessage!,
          key: const Key('command-error'),
          style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.error),
        ),
      );
      children.add(const SizedBox(height: 8));
    }

    if (result != null && result.executed) {
      children.add(
        Text(
          result.replayed ? 'Bereits erledigt.' : 'Erledigt.',
          key: const Key('command-done'),
          style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.success),
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }

    switch (prep.status) {
      case CommandPreparationStatus.ready:
        children.add(
          FilledButton(
            key: const Key('command-execute'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: onExecute,
            child: const Text('Ausführen'),
          ),
        );
      case CommandPreparationStatus.confirmationRequired:
        children.add(Text('Bitte bestätigen.', style: muted));
        children.add(const SizedBox(height: 8));
        children.add(
          FilledButton(
            key: const Key('command-confirm'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: onConfirm,
            child: const Text('Bestätigen'),
          ),
        );
        children.add(
          TextButton(
            key: const Key('command-cancel'),
            onPressed: onCancel,
            child: const Text('Abbrechen'),
          ),
        );
      case CommandPreparationStatus.needsResolution:
        children.add(
          Text(
            explain(prep.resolutionReason),
            key: const Key('command-needs-resolution'),
            style: muted,
          ),
        );
        if (prep.nextAction == CommandNextAction.openMealEdit) {
          children.add(const SizedBox(height: 8));
          children.add(
            OutlinedButton(
              key: const Key('command-open-meal-edit'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onOpenMealEdit,
              child: const Text('Essen bearbeiten'),
            ),
          );
        }
        if (prep.nextAction == CommandNextAction.refreshMeal) {
          children.add(const SizedBox(height: 8));
          children.add(
            OutlinedButton(
              key: const Key('command-refresh-meal'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onRefreshMeal,
              child: const Text('Neu vorschlagen'),
            ),
          );
        }
        if (prep.nextAction == CommandNextAction.openInventoryRepair) {
          children.add(const SizedBox(height: 8));
          children.add(
            OutlinedButton(
              key: const Key('command-open-kitchen'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onOpenKitchen,
              child: const Text('Küche öffnen'),
            ),
          );
        }
      case CommandPreparationStatus.previewRequired:
        if (prep.nextAction == CommandNextAction.nutritionPreview) {
          children.add(
            FilledButton(
              key: const Key('command-nutrition-preview'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onNutritionPreview,
              child: const Text('Nährwerte schätzen'),
            ),
          );
        } else {
          children.add(Text('Weitere Auswahl nötig', style: muted));
        }
      case CommandPreparationStatus.unsupported:
        children.add(
          Text(
            'Das kann ich noch nicht.',
            key: const Key('command-unsupported'),
            style: muted,
          ),
        );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/nested_navigation.dart';
import '../../../core/theme/app_colors.dart';
import '../../calories/widgets/ai_log_sheet.dart';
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
  });

  final CommandState state;
  final VoidCallback onExecute;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onNutritionPreview;
  final VoidCallback onOpenKitchen;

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
            'Weitere Auswahl nötig',
            key: const Key('command-needs-resolution'),
            style: muted,
          ),
        );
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

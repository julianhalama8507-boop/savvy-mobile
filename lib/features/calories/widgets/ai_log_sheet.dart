import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../voice/widgets/voice_capture_panel.dart';
import '../models/calories_models.dart';
import '../state/calories_controller.dart';

/// POL-57 pre-beta pass — the AI food-logging entry point, opened by both
/// the mic and the chat/speech-bubble icons on the Ernährung app bar (see
/// `CaloriesScreen`). Both icons converge on this exact sheet/flow — there
/// is no separate voice-only or text-only business logic.
///
/// This mirrors `KitchenAuditSheet`'s established shape (free-text
/// description → AI Gateway extraction → editable review → explicit
/// confirm) with one honest difference: unlike Kitchen Audit, there is no
/// local deterministic fallback for a nutrition estimate — an unavailable
/// provider is reported as exactly that, never a guessed value.
///
/// Voice and text converge on ONE review path: [VoiceCapturePanel] records
/// and transcribes (`POST /ai/{ws}/transcribe`), and the transcript is
/// dropped into the same text field and run through the same
/// [_AiLogSheetState._submit] → `nutrition-log-draft/extract` → editable
/// estimate → explicit "Loggen" confirmation as typed text. Nothing is
/// persisted before that confirmation.
///
/// [initialTranscript] (the universal command's nutrition preview) prefills
/// the field and runs the same extraction once; the draft is still only an
/// editable estimate until the user confirms "Loggen".
///
/// Voice batch: [mealSlot] / [loggedAt] / [clientKey] come from the spoken
/// command; the confirmation writes ONLY this one entry (a retry with the same
/// [clientKey] is the same entry). Resolves to `true` once the entry is saved.
Future<bool> showAiLogSheet(
  BuildContext context, {
  String? initialTranscript,
  String? mealSlot,
  String? loggedAt,
  String? clientKey,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: AiLogSheet(
        initialTranscript: initialTranscript,
        mealSlot: mealSlot,
        loggedAt: loggedAt,
        clientKey: clientKey,
      ),
    ),
  );
  return saved ?? false;
}

class AiLogSheet extends ConsumerStatefulWidget {
  const AiLogSheet({
    super.key,
    this.initialTranscript,
    this.mealSlot,
    this.loggedAt,
    this.clientKey,
  });

  final String? initialTranscript;
  final String? mealSlot;
  final String? loggedAt;
  final String? clientKey;

  @override
  ConsumerState<AiLogSheet> createState() => _AiLogSheetState();
}

class _AiLogSheetState extends ConsumerState<AiLogSheet> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final TextEditingController _kcal = TextEditingController();
  final TextEditingController _protein = TextEditingController();
  final TextEditingController _carbs = TextEditingController();
  final TextEditingController _fat = TextEditingController();

  bool _sending = false;
  NutritionLogDraftResult? _draft;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTranscript?.trim();
    if (initial != null && initial.isNotEmpty) {
      _input.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit();
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _description.dispose();
    _kcal.dispose();
    _protein.dispose();
    _carbs.dispose();
    _fat.dispose();
    super.dispose();
  }

  double? _parse(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed.replaceAll(',', '.'));
  }

  Future<void> _submit() async {
    final transcript = _input.text.trim();
    if (transcript.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
      _draft = null;
    });
    try {
      final draft = await ref
          .read(caloriesLogControllerProvider.notifier)
          .runNutritionLogDraft(transcript);
      if (!mounted) return;
      setState(() {
        _draft = draft;
        if (draft.hasDraft) {
          _description.text = draft.description!;
          _kcal.text = _formatNumber(draft.kcal!);
          _protein.text = _formatNumber(draft.proteinG ?? 0);
          _carbs.text = _formatNumber(draft.carbsG ?? 0);
          _fat.text = _formatNumber(draft.fatG ?? 0);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Schätzung konnte nicht durchgeführt werden.';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  static String _formatNumber(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);

  Future<void> _confirm() async {
    final name = _description.text.trim();
    final kcal = _parse(_kcal.text);
    if (name.isEmpty || kcal == null || kcal <= 0) {
      setState(() => _error = 'Bitte Name und gültige Kalorien angeben.');
      return;
    }
    for (final field in [_protein, _carbs, _fat]) {
      if (field.text.trim().isNotEmpty && _parse(field.text) == null) {
        setState(() => _error = 'Bitte gültige Zahlen eingeben.');
        return;
      }
    }
    setState(() => _error = null);

    final request = FoodLogRequest(
      name: name,
      kcal: kcal,
      // Confirmed from an AI (voice/text) estimate — distinct from a fully
      // manual entry so the log's provenance stays honest, per the
      // existing NutritionLogSource contract on the backend.
      source: 'voice_audit',
      proteinG: _parse(_protein.text),
      carbsG: _parse(_carbs.text),
      fatG: _parse(_fat.text),
      mealSlot: widget.mealSlot,
      loggedAt: widget.loggedAt,
      clientKey: widget.clientKey,
    );

    final ok =
        await ref.read(caloriesUiControllerProvider.notifier).submitManualLog(request);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = _draft;
    final ui = ref.watch(caloriesUiControllerProvider);
    final error = _error ?? ui.submitError;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome_rounded,
                    color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mahlzeit loggen', style: theme.textTheme.titleLarge),
                    Text(
                      'Beschreibe, was du gegessen hast. Du prüfst und '
                      'bestätigst, bevor etwas gespeichert wird.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          VoiceCapturePanel(
            enabled: !_sending,
            onTranscript: (transcript) {
              _input.text = transcript;
              _submit();
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _input,
            minLines: 2,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: '… oder tippe: „250g Skyr mit einer Banane“',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _sending ? null : _submit,
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(_sending ? 'Schätze Nährwerte …' : 'Schätzung anfordern'),
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            Text(error, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
          ],
          if (draft != null && draft.isUnavailable) ...[
            const SizedBox(height: 16),
            _UnavailableCard(draft: draft),
          ],
          if (draft != null && draft.status == 'ok' && !draft.hasDraft) ...[
            const SizedBox(height: 16),
            Text(
              'Keine Mahlzeit erkannt. Versuche es mit konkreteren Mengen und '
              'Namen, z. B. „250g Skyr“.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (draft != null && draft.hasDraft) ...[
            const SizedBox(height: 16),
            _DraftReviewCard(
              draft: draft,
              descriptionController: _description,
              kcalController: _kcal,
              proteinController: _protein,
              carbsController: _carbs,
              fatController: _fat,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: ui.isSubmitting ? null : _confirm,
              child: ui.isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Loggen'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Honest "no local fallback" messaging — distinct wording per reason so
/// the person understands whether this is a config gap (no key) or a
/// transient failure (timeout/error), never a fabricated success.
class _UnavailableCard extends StatelessWidget {
  const _UnavailableCard({required this.draft});

  final NutritionLogDraftResult draft;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = switch (draft.errorCode) {
      'ai_disabled' =>
        'Die KI ist serverseitig nicht konfiguriert – Schätzungen sind gerade '
            'nicht verfügbar.',
      'ai_timeout' =>
        'Die KI hat nicht rechtzeitig geantwortet. Bitte versuche es erneut.',
      _ =>
        'Die KI war gerade nicht erreichbar. Bitte versuche es erneut oder '
            'nutze den manuellen Eintrag.',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message,
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
          ),
        ],
      ),
    );
  }
}

/// The editable review card — every field is an AI ESTIMATE and must be
/// presented and treated as one until the user explicitly confirms it via
/// the "Loggen" action above (never auto-logged).
class _DraftReviewCard extends StatelessWidget {
  const _DraftReviewCard({
    required this.draft,
    required this.descriptionController,
    required this.kcalController,
    required this.proteinController,
    required this.carbsController,
    required this.fatController,
  });

  final NutritionLogDraftResult draft;
  final TextEditingController descriptionController;
  final TextEditingController kcalController;
  final TextEditingController proteinController;
  final TextEditingController carbsController;
  final TextEditingController fatController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 14, color: AppColors.secondaryAccent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'KI-SCHÄTZUNG – BITTE KURZ PRÜFEN',
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: AppColors.secondaryAccent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: descriptionController,
            style: theme.textTheme.bodyMedium,
            decoration: const InputDecoration(isDense: true, labelText: 'Beschreibung'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _numberField(kcalController, 'Kalorien (kcal)', theme),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _numberField(carbsController, 'Carbs (g)', theme)),
              const SizedBox(width: 6),
              Expanded(child: _numberField(proteinController, 'Protein (g)', theme)),
              const SizedBox(width: 6),
              Expanded(child: _numberField(fatController, 'Fett (g)', theme)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _numberField(TextEditingController controller, String label, ThemeData theme) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(isDense: true, labelText: label),
    );
  }
}

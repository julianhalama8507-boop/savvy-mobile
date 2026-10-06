import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/cross_world_refresh.dart';
import '../../core/audio/audio_capture_controller.dart';
import '../../core/cache/resolution_cache.dart';
import '../../core/network/api_exception.dart';
import '../../core/observability/analytics.dart';
import '../../core/observability/analytics_events.dart';
import '../../core/utils/idempotency_key.dart';
import '../auth/state/session_controller.dart';
import '../commands/data/command_repository.dart';
import '../commands/models/command_models.dart';
import '../commands/state/command_context.dart';
import '../settings/preferences/learned_preferences.dart';
import '../shopping/state/northstar_shopping_controller.dart';
import '../undo/undo_controller.dart';
import '../voice/data/transcription_repository.dart';

/// The signed threshold: the mic must be HELD this long before recording
/// starts. Deliberately not Flutter's long-press timeout.
const Duration kHoldToRecordThreshold = Duration(seconds: 2);

/// How long a success/info message stays before it disappears on its own.
const Duration kVoiceFeedbackLifetime = Duration(seconds: 4);

enum VoicePhase {
  idle,

  /// Finger is down, the 2-second threshold has not elapsed yet.
  holding,

  /// Threshold reached; permission / recorder start in flight.
  startingRecording,
  recording,
  transcribing,
  understanding,
  applying,

  /// A command needs a deliberate yes (e.g. "mark meal as eaten").
  awaitingConfirmation,
  done,
  error,
}

enum VoiceFeedbackKind { pending, success, info, error }

/// What a small inline action under a message should do. The widget layer maps
/// these to the existing screens/sheets - the controller never navigates.
sealed class VoiceFollowUp {
  const VoiceFollowUp();
}

class VoiceOpenAppSettings extends VoiceFollowUp {
  const VoiceOpenAppSettings();
}

class VoiceOpenMealEdit extends VoiceFollowUp {
  const VoiceOpenMealEdit();
}

class VoiceOpenKitchen extends VoiceFollowUp {
  const VoiceOpenKitchen();
}

class VoiceOpenNutritionPreview extends VoiceFollowUp {
  const VoiceOpenNutritionPreview(this.transcript);
  final String transcript;
}

class VoiceRefreshMeal extends VoiceFollowUp {
  const VoiceRefreshMeal();
}

@immutable
class VoiceState {
  const VoiceState({
    this.phase = VoicePhase.idle,
    this.message,
    this.kind = VoiceFeedbackKind.info,
    this.followUp,
    this.pendingConfirmation,
  });

  final VoicePhase phase;
  final String? message;
  final VoiceFeedbackKind kind;
  final VoiceFollowUp? followUp;

  /// Human-readable summary of the command waiting for confirmation.
  final String? pendingConfirmation;

  /// Anything between "finger down" and "command applied": the mic cannot be
  /// pressed again meanwhile (except while only holding).
  bool get busy => switch (phase) {
    VoicePhase.startingRecording ||
    VoicePhase.recording ||
    VoicePhase.transcribing ||
    VoicePhase.understanding ||
    VoicePhase.applying => true,
    _ => false,
  };

  bool get recording => phase == VoicePhase.recording;
}

class _PendingCommand {
  _PendingCommand({
    required this.intent,
    required this.context,
    required this.key,
    required this.summary,
    required this.path,
    required this.timings,
  });

  final CommandIntent intent;
  final CommandContext context;
  final String key;
  final String summary;
  final VoiceResolutionPath path;
  final _Timings timings;
}

class _Timings {
  final Stopwatch total = Stopwatch()..start();
  int transcribeMs = 0;
  int resolveMs = 0;
  int executeMs = 0;
  int refreshMs = 0;
}

/// German one-line description of what a command does (never contains
/// anything the user did not say).
String describeCommand(CommandIntent intent) {
  final name = intent.itemName;
  final amount = intent.amount;
  final qty =
      amount == null
          ? ''
          : '${amount == amount.roundToDouble() ? amount.toStringAsFixed(0) : amount}'
              '${intent.unit == null ? '' : ' ${intent.unit}'}';
  return switch (intent.intentType) {
    CommandIntentType.logSnack =>
      'Snack loggen${name == null ? '' : ': $name'}',
    CommandIntentType.addShoppingItem =>
      '${[if (qty.isNotEmpty) qty, name ?? 'Artikel'].join(' ')} zum Einkauf hinzugefügt',
    CommandIntentType.removeShoppingItem =>
      'Vom Einkauf entfernt${name == null ? '' : ': $name'}',
    CommandIntentType.correctInventory =>
      'Vorrat korrigieren${name == null ? '' : ': $name'}',
    CommandIntentType.replaceIngredient =>
      'Zutat ersetzen${intent.sourceIngredientName == null ? '' : ': ${intent.sourceIngredientName}'}'
          '${intent.replacementIngredientName == null ? '' : ' → ${intent.replacementIngredientName}'}',
    CommandIntentType.changeMeal => 'Mahlzeit ändern',
    CommandIntentType.rejectRecipe => 'Rezept abgelehnt – neuer Vorschlag',
    CommandIntentType.setPreference =>
      '${intent.preferenceSentiment == CommandSentiment.dislike ? 'Nicht mehr gewünscht' : 'Gemerkt'}'
          '${intent.preferenceSubject == null ? '' : ': ${intent.preferenceSubject}'}',
    CommandIntentType.markMealDone => 'Mahlzeit als erledigt markieren',
    CommandIntentType.unsupported => 'Nicht unterstützt',
  };
}

/// Plain-language reason a command could not be applied. The backend owns the
/// decision; this only explains it. Unknown reasons stay generic.
String explainResolution(String? reason) => switch (reason) {
  'missing_focused_meal' || 'focus_not_found' =>
    'Dafür brauche ich ein geplantes Essen. Öffne es auf der Essen-Karte.',
  'ingredient_not_in_meal' =>
    'Diese Zutat ist in deinem Essen nicht enthalten.',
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
  'no_recipe_truth' =>
    'Für dieses Essen gibt es kein Rezept, das ich ablehnen könnte.',
  'derived_need_requires_meal_change' =>
    'Dieser Einkauf ergibt sich aus deinem Essen. Ändere das Essen statt der Liste.',
  'need_not_cancellable' => 'Dieser Einkauf lässt sich nicht entfernen.',
  'need_already_fulfilled' => 'Dieser Einkauf ist schon erledigt.',
  'missing_amount' || 'missing_unit' =>
    'Wie viel genau? Sag zum Beispiel „2 Liter Hafermilch auf die Einkaufsliste“.',
  'missing_item_name' => 'Was soll auf die Liste? Bitte nenne den Artikel.',
  _ => 'Das habe ich nicht eindeutig verstanden. Es wurde nichts geändert.',
};

/// The single voice-command pipeline behind the large microphone:
///
///   press & HOLD (2 s) -> record -> release -> transcribe -> interpret
///   (cache / deterministic / AI) -> apply directly -> register Undo.
///
/// There is no intermediate menu and no second confirmation for a normal,
/// reversible command. A command that cannot be mapped safely mutates NOTHING
/// and shows one small inline message. Every exit path (release too early,
/// pointer cancel, app pause, permission denied, any error) leaves the
/// recorder released and the state non-busy.
class VoiceCommandController extends Notifier<VoiceState> {
  Timer? _holdTimer;
  Timer? _feedbackTimer;
  bool _releasedWhileStarting = false;
  bool _abortRequested = false;
  bool _disposed = false;
  _PendingCommand? _pending;

  /// Whether a command is waiting for the user's explicit "Ja".
  bool get hasPendingConfirmation => _pending != null;

  @override
  VoiceState build() {
    _disposed = false;
    // Keep the (auto-dispose) recorder alive while this controller lives.
    ref.listen(audioCaptureControllerProvider, (_, _) {});
    // Logout / workspace switch: whatever was recording, pending or shown
    // belonged to the previous session - abort it and forget it.
    ref.listen<(int?, String?)>(
      sessionControllerProvider.select((async) {
        final s = async.valueOrNull;
        return (s?.userId, s?.workspaceId);
      }),
      (previous, next) {
        if (previous == next) return;
        _holdTimer?.cancel();
        _holdTimer = null;
        _feedbackTimer?.cancel();
        _pending = null;
        if (state.recording || state.phase == VoicePhase.startingRecording) {
          _abortRequested = true;
          if (state.recording) unawaited(_abortRecording());
        }
        state = const VoiceState();
      },
    );
    ref.onDispose(() {
      _disposed = true;
      _holdTimer?.cancel();
      _feedbackTimer?.cancel();
      _pending = null;
    });
    return const VoiceState();
  }

  // ---------------------------------------------------------------- gesture
  /// Finger/pointer went down on the mic. Nothing is recorded or submitted yet.
  void pressStart() {
    if (state.busy || state.phase == VoicePhase.holding) return;
    _feedbackTimer?.cancel();
    _pending = null;
    _releasedWhileStarting = false;
    _abortRequested = false;
    _holdTimer?.cancel();
    state = const VoiceState(phase: VoicePhase.holding);
    _holdTimer = Timer(kHoldToRecordThreshold, _onHoldElapsed);
  }

  /// Finger lifted. Before the threshold: a clean cancel (no menu, nothing
  /// recorded). While recording: stop and submit exactly once.
  void pressEnd() {
    switch (state.phase) {
      case VoicePhase.holding:
        _holdTimer?.cancel();
        _holdTimer = null;
        state = const VoiceState();
      case VoicePhase.startingRecording:
        _releasedWhileStarting = true;
      case VoicePhase.recording:
        unawaited(_stopAndSubmit());
      default:
        break;
    }
  }

  /// The pointer sequence was cancelled by the system (scroll steal, call, ...)
  /// or the app was paused: abort safely, release the recorder, submit nothing.
  void pressCancel() {
    switch (state.phase) {
      case VoicePhase.holding:
        _holdTimer?.cancel();
        _holdTimer = null;
        state = const VoiceState();
      case VoicePhase.startingRecording:
        _abortRequested = true;
      case VoicePhase.recording:
        unawaited(_abortRecording());
      default:
        break;
    }
  }

  /// Screen-reader activation (no 2-second hold possible): toggles recording.
  /// A normal finger tap never reaches this - it is a semantics action only.
  void toggleForAccessibility() {
    if (state.recording) {
      pressEnd();
    } else if (!state.busy) {
      _holdTimer?.cancel();
      _releasedWhileStarting = false;
      _abortRequested = false;
      state = const VoiceState(phase: VoicePhase.startingRecording);
      unawaited(_beginRecording());
    }
  }

  // --------------------------------------------------------------- recording
  void _onHoldElapsed() {
    _holdTimer = null;
    if (state.phase != VoicePhase.holding) return;
    state = const VoiceState(phase: VoicePhase.startingRecording);
    unawaited(_beginRecording());
  }

  Future<void> _beginRecording() async {
    final capture = ref.read(audioCaptureControllerProvider.notifier);
    await capture.start();
    if (_disposed) return;
    final status = ref.read(audioCaptureControllerProvider).status;
    switch (status) {
      case AudioCaptureStatus.recording:
        if (_abortRequested) {
          await _abortRecording();
        } else if (_releasedWhileStarting) {
          await _stopAndSubmit();
        } else {
          state = const VoiceState(phase: VoicePhase.recording);
        }
      case AudioCaptureStatus.permissionDenied:
        capture.dismissMessage();
        _fail(
          'Ohne Mikrofon-Zugriff kann ich dich nicht hören. '
          'Erlaube ihn in den Einstellungen.',
          followUp: const VoiceOpenAppSettings(),
        );
      case AudioCaptureStatus.unsupported:
        _fail('Spracheingabe wird auf diesem Gerät nicht unterstützt.');
      default:
        final message =
            ref.read(audioCaptureControllerProvider).errorMessage ??
            'Die Aufnahme konnte nicht gestartet werden.';
        capture.dismissMessage();
        _fail(message);
    }
  }

  Future<void> _abortRecording() async {
    await ref.read(audioCaptureControllerProvider.notifier).cancel();
    if (_disposed) return;
    state = const VoiceState();
  }

  Future<void> _stopAndSubmit() async {
    if (state.phase != VoicePhase.recording &&
        state.phase != VoicePhase.startingRecording) {
      return;
    }
    final timings = _Timings();
    // Visible, immediate pending state: the user sees the app reacting the
    // moment the finger lifts.
    _pendingMessage(VoicePhase.transcribing, 'Wird verstanden …');
    final capture = ref.read(audioCaptureControllerProvider.notifier);
    final audio = await capture.stop();
    if (_disposed) return;
    if (audio == null) {
      final message =
          ref.read(audioCaptureControllerProvider).errorMessage ??
          'Die Aufnahme war zu kurz. Halte das Mikrofon gedrückt, während du sprichst.';
      capture.dismissMessage();
      _fail(message, outcome: VoiceCommandOutcome.cancelled, timings: timings);
      return;
    }
    await _transcribeAndRun(audio, timings);
  }

  // ---------------------------------------------------------------- pipeline
  Future<void> _transcribeAndRun(RecordedAudio audio, _Timings timings) async {
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final sw = Stopwatch()..start();
    final TranscriptionResult transcription;
    try {
      transcription = await ref
          .read(transcriptionRepositoryProvider)
          .transcribe(workspaceId, audio);
    } catch (error) {
      if (_disposed) return;
      _fail(_friendly(error), timings: timings);
      return;
    }
    timings.transcribeMs = sw.elapsedMilliseconds;
    if (_disposed) return;
    if (transcription.isUnavailable) {
      _fail(
        'Sprachbefehle sind gerade nicht verfügbar.',
        kind: VoiceFeedbackKind.info,
        outcome: VoiceCommandOutcome.unavailable,
        timings: timings,
      );
      return;
    }
    if (!transcription.hasTranscript) {
      _fail(
        'Ich habe nichts verstanden. Bitte versuche es noch einmal.',
        kind: VoiceFeedbackKind.info,
        outcome: VoiceCommandOutcome.cancelled,
        timings: timings,
      );
      return;
    }
    await _runTranscript(transcription.transcript, timings);
  }

  /// Interprets and applies [transcript]. Public so the exact pipeline that
  /// follows speech-to-text is testable (and reusable for typed commands).
  Future<void> runTranscript(String transcript) =>
      _runTranscript(transcript, _Timings());

  Future<void> _runTranscript(String transcript, _Timings timings) async {
    _pendingMessage(VoicePhase.understanding, 'Wird verstanden …');
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final context = ref.read(commandContextProvider);
    final cache = ref.read(resolutionCacheProvider);
    final repository = ref.read(commandRepositoryProvider);

    final sw = Stopwatch()..start();
    CommandIntent? intent;
    CommandPreparation? preparation;
    var path = VoiceResolutionPath.none;

    // 1) cached interpretation (meaning only - execution below is always fresh)
    final cached = cache.intent(context.surface, transcript);
    if (cached != null) {
      intent = cached;
      path = VoiceResolutionPath.cache;
    } else {
      // 2) deterministic fast path / AI on the backend, one round trip
      try {
        final extraction = await repository.extractIntent(
          workspaceId,
          transcript: transcript,
          context: context,
        );
        if (_disposed) return;
        timings.resolveMs = sw.elapsedMilliseconds;
        if (!extraction.available) {
          _fail(
            'Sprachbefehle sind gerade nicht verfügbar.',
            kind: VoiceFeedbackKind.info,
            outcome: VoiceCommandOutcome.unavailable,
            timings: timings,
          );
          return;
        }
        intent = extraction.intent!;
        preparation = extraction.preparation!;
        path =
            extraction.provider == 'deterministic'
                ? VoiceResolutionPath.deterministic
                : VoiceResolutionPath.ai;
      } catch (error) {
        if (_disposed) return;
        timings.resolveMs = sw.elapsedMilliseconds;
        _fail(_friendly(error), timings: timings);
        return;
      }
    }
    if (cached != null) timings.resolveMs = sw.elapsedMilliseconds;

    // 3) decide from the DETERMINISTIC preparation (a cached intent has none:
    //    the backend's execute re-prepares and refuses anything not ready).
    if (preparation != null) {
      switch (preparation.status) {
        case CommandPreparationStatus.confirmationRequired:
          cache.putIntent(context.surface, transcript, intent);
          _pending = _PendingCommand(
            intent: intent,
            context: context,
            key: generateIdempotencyKey(),
            summary: describeCommand(intent),
            path: path,
            timings: timings,
          );
          state = VoiceState(
            phase: VoicePhase.awaitingConfirmation,
            pendingConfirmation: describeCommand(intent),
            message: describeCommand(intent),
            kind: VoiceFeedbackKind.info,
          );
          return;
        case CommandPreparationStatus.needsResolution:
          _finishWithoutMutation(
            explainResolution(preparation.resolutionReason),
            followUp: _followUpFor(preparation, transcript),
            outcome: VoiceCommandOutcome.needsResolution,
            path: path,
            timings: timings,
          );
          return;
        case CommandPreparationStatus.previewRequired:
          _finishWithoutMutation(
            'Dafür schätze ich zuerst die Nährwerte – du bestätigst sie danach.',
            followUp:
                preparation.nextAction == CommandNextAction.nutritionPreview
                    ? VoiceOpenNutritionPreview(transcript)
                    : null,
            outcome: VoiceCommandOutcome.needsResolution,
            path: path,
            timings: timings,
          );
          return;
        case CommandPreparationStatus.unsupported:
          _finishWithoutMutation(
            'Das kann ich noch nicht. Es wurde nichts geändert.',
            outcome: VoiceCommandOutcome.needsResolution,
            path: path,
            timings: timings,
          );
          return;
        case CommandPreparationStatus.ready:
          cache.putIntent(context.surface, transcript, intent);
      }
    }

    await _apply(
      intent: intent,
      context: context,
      key: generateIdempotencyKey(),
      confirmed: false,
      path: path,
      timings: timings,
      transcript: transcript,
    );
  }

  /// The deliberate "Ja" for a command that needed one.
  Future<void> confirmPending() async {
    final pending = _pending;
    if (pending == null || state.phase != VoicePhase.awaitingConfirmation) {
      return;
    }
    _pending = null;
    await _apply(
      intent: pending.intent,
      context: pending.context,
      key: pending.key,
      confirmed: true,
      path: pending.path,
      timings: pending.timings,
    );
  }

  void dismissFeedback() {
    _feedbackTimer?.cancel();
    _pending = null;
    if (!state.busy) state = const VoiceState();
  }

  Future<void> _apply({
    required CommandIntent intent,
    required CommandContext context,
    required String key,
    required bool confirmed,
    required VoiceResolutionPath path,
    required _Timings timings,
    String? transcript,
  }) async {
    _pendingMessage(VoicePhase.applying, 'Wird ausgeführt …');
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    final repository = ref.read(commandRepositoryProvider);

    // Undo of a preference needs the stance it replaces; without a reliable
    // read we do not offer an Undo that could silently destroy a prior choice.
    IngredientStance? previousStance;
    var previousKnown = true;
    if (intent.intentType == CommandIntentType.setPreference) {
      try {
        final learned = await ref
            .read(preferencesRepositoryProvider)
            .fetchLearned(workspaceId);
        final key = intent.preferenceSubject;
        previousStance = _previousExplicitStance(learned, key);
      } catch (_) {
        previousKnown = false;
      }
      if (_disposed) return;
    }

    final sw = Stopwatch()..start();
    final CommandExecutionResult result;
    try {
      result = await repository.execute(
        workspaceId,
        CommandExecuteRequest(
          intent: intent,
          context: context,
          idempotencyKey: key,
          source: CommandSource.voice,
          confirmed: confirmed,
        ),
      );
    } catch (error) {
      if (_disposed) return;
      timings.executeMs = sw.elapsedMilliseconds;
      if (transcript != null) {
        // The cached meaning may be stale or wrong: never reuse it blindly.
        ref
            .read(resolutionCacheProvider)
            .invalidateIntent(context.surface, transcript);
      }
      _fail(_friendly(error), timings: timings, path: path);
      return;
    }
    timings.executeMs = sw.elapsedMilliseconds;
    if (_disposed) return;

    if (!result.executed) {
      final prep = result.preparation;
      if (prep.status == CommandPreparationStatus.confirmationRequired &&
          !confirmed) {
        _pending = _PendingCommand(
          intent: intent,
          context: context,
          key: key,
          summary: describeCommand(intent),
          path: path,
          timings: timings,
        );
        state = VoiceState(
          phase: VoicePhase.awaitingConfirmation,
          pendingConfirmation: describeCommand(intent),
          message: describeCommand(intent),
        );
        return;
      }
      if (transcript != null) {
        ref
            .read(resolutionCacheProvider)
            .invalidateIntent(context.surface, transcript);
      }
      _finishWithoutMutation(
        explainResolution(prep.resolutionReason),
        followUp: _followUpFor(prep, transcript),
        outcome: VoiceCommandOutcome.needsResolution,
        path: path,
        timings: timings,
      );
      return;
    }

    // The mutation is persisted: the user sees the result and the (single)
    // Undo AT ONCE. Converging the other surfaces is secondary I/O - it runs
    // concurrently and is never on the critical path to the visible result.
    final refreshWatch = Stopwatch()..start();
    final converged = _converge(intent.intentType);
    _registerUndo(
      intent,
      result,
      previousStance: previousStance,
      previousKnown: previousKnown,
    );
    _succeed(
      describeCommand(intent),
      path: path,
      timings: timings,
      report: false,
    );
    await converged;
    timings.refreshMs = refreshWatch.elapsedMilliseconds;
    _report(path, VoiceCommandOutcome.applied, timings);
  }

  IngredientStance _previousExplicitStance(
    LearnedPreferences learned,
    String? subject,
  ) {
    if (subject == null) return IngredientStance.neutral;
    final needle = subject.trim().toLowerCase();
    for (final p in learned.ingredients) {
      if (!p.explicit) continue;
      if (p.displayName.toLowerCase() == needle ||
          p.subjectKey.toLowerCase() == needle) {
        return p.state == 'liked'
            ? IngredientStance.like
            : IngredientStance.dislike;
      }
    }
    return IngredientStance.neutral;
  }

  Future<void> _converge(CommandIntentType type) async {
    try {
      await Future.wait([
        refreshAfterCommand(ref, type),
        if ((type == CommandIntentType.addShoppingItem ||
                type == CommandIntentType.removeShoppingItem) &&
            ref.exists(northstarShoppingControllerProvider))
          ref.read(northstarShoppingControllerProvider.notifier).refresh(),
      ]);
    } catch (_) {
      // Secondary refresh only: an applied command is never reported as failed;
      // the refreshed controllers surface their own error state.
    }
  }

  void _registerUndo(
    CommandIntent intent,
    CommandExecutionResult result, {
    required IngredientStance? previousStance,
    required bool previousKnown,
  }) {
    final undo = ref.read(undoControllerProvider.notifier);
    final workspaceId = ref.read(activeWorkspaceIdProvider);

    if (intent.intentType == CommandIntentType.addShoppingItem &&
        result.shoppingNeedId != null &&
        !result.replayed) {
      final needId = result.shoppingNeedId!;
      undo.register(
        label: describeCommand(intent),
        revert: () async {
          final reverted = await ref
              .read(commandRepositoryProvider)
              .execute(
                workspaceId,
                CommandExecuteRequest(
                  intent: const CommandIntent(
                    intentType: CommandIntentType.removeShoppingItem,
                    confidence: CommandConfidence.high,
                  ),
                  context: CommandContext(
                    surface: CommandSurface.shopping,
                    focusedShoppingNeedId: needId,
                  ),
                  idempotencyKey: generateIdempotencyKey(),
                  source: CommandSource.ui,
                  confirmed: true,
                ),
              );
          if (!reverted.executed) {
            throw StateError('Undo was not applied by the backend');
          }
          await _converge(CommandIntentType.removeShoppingItem);
        },
      );
      return;
    }

    final productKey = result.preparation.target.productKey;
    if (intent.intentType == CommandIntentType.setPreference &&
        !result.replayed &&
        previousKnown &&
        productKey != null &&
        previousStance != null) {
      undo.register(
        label: describeCommand(intent),
        revert: () async {
          await ref
              .read(preferencesRepositoryProvider)
              .correctIngredient(
                workspaceId,
                productKey: productKey,
                stance: previousStance,
              );
          await _converge(CommandIntentType.setPreference);
        },
      );
    }
  }

  VoiceFollowUp? _followUpFor(CommandPreparation prep, String? transcript) =>
      switch (prep.nextAction) {
        CommandNextAction.openMealEdit => const VoiceOpenMealEdit(),
        CommandNextAction.openInventoryRepair => const VoiceOpenKitchen(),
        CommandNextAction.refreshMeal => const VoiceRefreshMeal(),
        CommandNextAction.nutritionPreview when transcript != null =>
          VoiceOpenNutritionPreview(transcript),
        _ => null,
      };

  // ------------------------------------------------------------------ state
  void _pendingMessage(VoicePhase phase, String text) {
    _feedbackTimer?.cancel();
    state = VoiceState(
      phase: phase,
      message: text,
      kind: VoiceFeedbackKind.pending,
    );
  }

  void _succeed(
    String text, {
    required VoiceResolutionPath path,
    required _Timings timings,
    bool report = true,
  }) {
    state = VoiceState(
      phase: VoicePhase.done,
      message: text,
      kind: VoiceFeedbackKind.success,
    );
    _scheduleClear();
    if (report) _report(path, VoiceCommandOutcome.applied, timings);
  }

  void _finishWithoutMutation(
    String text, {
    VoiceFollowUp? followUp,
    required VoiceCommandOutcome outcome,
    required VoiceResolutionPath path,
    required _Timings timings,
  }) {
    state = VoiceState(
      phase: VoicePhase.done,
      message: text,
      kind: VoiceFeedbackKind.info,
      followUp: followUp,
    );
    // An actionable message stays until dismissed or acted on.
    if (followUp == null) _scheduleClear();
    _report(path, outcome, timings);
  }

  void _fail(
    String text, {
    VoiceFollowUp? followUp,
    VoiceFeedbackKind kind = VoiceFeedbackKind.error,
    VoiceCommandOutcome outcome = VoiceCommandOutcome.failed,
    VoiceResolutionPath path = VoiceResolutionPath.none,
    _Timings? timings,
  }) {
    _holdTimer?.cancel();
    _holdTimer = null;
    state = VoiceState(
      phase: VoicePhase.error,
      message: text,
      kind: kind,
      followUp: followUp,
    );
    if (followUp == null) _scheduleClear();
    if (timings != null) _report(path, outcome, timings);
  }

  void _scheduleClear() {
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(kVoiceFeedbackLifetime, () {
      if (!state.busy && state.phase != VoicePhase.awaitingConfirmation) {
        state = const VoiceState();
      }
    });
  }

  void _report(
    VoiceResolutionPath path,
    VoiceCommandOutcome outcome,
    _Timings timings,
  ) {
    analytics.capture(
      VoiceCommandTimed(
        path: path,
        outcome: outcome,
        transcribeMs: timings.transcribeMs,
        resolveMs: timings.resolveMs,
        executeMs: timings.executeMs,
        refreshMs: timings.refreshMs,
        totalMs: timings.total.elapsedMilliseconds,
      ),
    );
  }

  /// A short, safe sentence for any failure - never a raw exception.
  String _friendly(Object error) {
    if (error is ApiException) {
      if (error.isCancelled) return 'Abgebrochen.';
      if (error.errorCode == 'ai_busy') {
        return 'Eine Anfrage läuft noch. Bitte gleich noch einmal.';
      }
      if (error.errorCode == 'ai_debounced' ||
          error.errorCode == 'ai_rate_limited') {
        return 'Zu viele Anfragen hintereinander. Bitte kurz warten.';
      }
      if (error.isConnectionError) {
        return 'Keine Verbindung. Der Befehl wurde nicht ausgeführt.';
      }
      return 'Das hat nicht geklappt. Es wurde nichts geändert.';
    }
    return 'Das hat nicht geklappt. Es wurde nichts geändert.';
  }
}

final voiceCommandControllerProvider =
    NotifierProvider<VoiceCommandController, VoiceState>(
      VoiceCommandController.new,
    );

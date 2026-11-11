import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation.dart';
import '../../app/nested_navigation.dart';
import '../../core/design/motion.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../calories/widgets/ai_log_sheet.dart';
import '../meals/northstar/state/northstar_meal_controller.dart';
import '../meals/northstar/widgets/meal_edit_sheet.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;

import 'capture_navigation.dart';
import 'voice_command_controller.dart';

/// Diameters of the capture controls. The microphone is the dominant control:
/// roughly twice the radius of the old 34 px mic bubble.
const double kCaptureMicDiameter = 76;
const double kCaptureSideDiameter = 56;

/// The ONE floating capture zone under the World Card:
///
///   LEFT   product capture - ONE tap opens POLAWARE's own barcode / QR scanner
///   CENTER large microphone - press and HOLD for ~2 s to record
///   RIGHT  receipt capture - ONE tap opens the receipt photo capture
///
/// No pill, no copy, and no chooser in front of either camera: each control
/// does one thing at once. Clean floating controls that stay inside the safe
/// area and are fully described to accessibility services.
class CaptureZone extends ConsumerWidget {
  const CaptureZone({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(
      selectedTabProvider.select((tab) => SavvyWorld.forTab(tab).accent),
    );
    return Padding(
      key: const Key('capture-zone'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _SideButton(
            key: const Key('capture-product-button'),
            icon: Icons.qr_code_scanner_rounded,
            tooltip: 'Produkt scannen: Barcode oder QR-Code',
            accent: accent,
            onPressed: () => openScanCapture(context),
          ),
          const SizedBox(width: 32),
          HoldToRecordMic(accent: accent),
          const SizedBox(width: 32),
          _SideButton(
            key: const Key('capture-receipt-button'),
            icon: Icons.receipt_long_rounded,
            tooltip: 'Kassenbon fotografieren',
            accent: accent,
            // Straight into the photo: the capture screen underneath keeps
            // the gallery / barcode / manual paths for whoever cancels it.
            onPressed:
                () => openReceiptCapture(
                  context,
                  initialPhoto: ImageSource.camera,
                ),
          ),
        ],
      ),
    );
  }
}

class _SideButton extends StatefulWidget {
  const _SideButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.accent,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color accent;

  /// Opens a capture flow and completes when it was left again.
  final Future<void> Function() onPressed;

  @override
  State<_SideButton> createState() => _SideButtonState();
}

class _SideButtonState extends State<_SideButton> {
  bool _open = false;

  /// One capture flow at a time: a second tap while the first camera route is
  /// still opening (or open) never pushes a second one.
  Future<void> _press() async {
    if (_open) return;
    _open = true;
    try {
      await widget.onPressed();
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = widget.icon;
    final tooltip = widget.tooltip;
    final accent = widget.accent;
    final onPressed = _press;
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: AppColors.surfaceElevated,
          shape: CircleBorder(
            side: BorderSide(color: accent.withValues(alpha: 0.5)),
          ),
          elevation: 4,
          shadowColor: accent.withValues(alpha: 0.3),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () {
              HapticFeedback.selectionClick();
              onPressed();
            },
            child: SizedBox(
              width: kCaptureSideDiameter,
              height: kCaptureSideDiameter,
              child: Icon(icon, color: accent, size: 26),
            ),
          ),
        ),
      ),
    );
  }
}

/// The large microphone with the signed gesture contract:
///
///  * a short press does NOTHING (no recording, no menu);
///  * holding for 2.0 s starts recording immediately;
///  * while recording the mic visibly pulses;
///  * releasing stops and submits; a system pointer cancel / app pause aborts
///    safely and releases the recorder.
class HoldToRecordMic extends ConsumerStatefulWidget {
  const HoldToRecordMic({super.key, required this.accent});

  final Color accent;

  @override
  ConsumerState<HoldToRecordMic> createState() => _HoldToRecordMicState();
}

class _HoldToRecordMicState extends ConsumerState<HoldToRecordMic>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _hold;
  late final AnimationController _pulse;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _hold = AnimationController(vsync: this, duration: kHoldToRecordThreshold);
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    // Animations follow the phase from outside of build (never setState-in-build).
    ref.listenManual<VoicePhase>(
      voiceCommandControllerProvider.select((s) => s.phase),
      (previous, next) => _syncAnimations(
        next,
        MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hold.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No background recording, ever: leaving the foreground aborts safely.
    //
    // `inactive` is deliberately NOT treated as leaving: on iOS it is reported
    // for every transient system overlay (the microphone permission alert, a
    // notification banner, Control Center) while the app stays in front. When
    // such an overlay really takes the touch, the pointer-cancel event below
    // ends the gesture - treating `inactive` itself as an abort only made the
    // first recording vanish silently behind the permission alert.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _pointer = null;
      ref.read(voiceCommandControllerProvider.notifier).pressCancel();
    }
  }

  void _syncAnimations(VoicePhase phase, bool reduceMotion) {
    if (phase == VoicePhase.holding && !reduceMotion) {
      if (!_hold.isAnimating && _hold.value == 0) _hold.forward(from: 0);
    } else if (_hold.value != 0 || _hold.isAnimating) {
      _hold.stop();
      _hold.value = 0;
    }
    if (phase == VoicePhase.recording && !reduceMotion) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating || _pulse.value != 0) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null) return; // only the first finger drives the gesture
    _pointer = event.pointer;
    ref.read(voiceCommandControllerProvider.notifier).pressStart();
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    ref.read(voiceCommandControllerProvider.notifier).pressEnd();
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    ref.read(voiceCommandControllerProvider.notifier).pressCancel();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(voiceCommandControllerProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = widget.accent;
    final recording = state.phase == VoicePhase.recording;
    final holding = state.phase == VoicePhase.holding;
    final working =
        state.phase == VoicePhase.transcribing ||
        state.phase == VoicePhase.understanding ||
        state.phase == VoicePhase.applying ||
        state.phase == VoicePhase.startingRecording;

    final label =
        recording
            ? 'Aufnahme läuft. Loslassen zum Senden.'
            : 'Sprachbefehl. Mikrofon gedrückt halten, dann sprechen.';

    return Semantics(
      button: true,
      label: label,
      hint: 'Zum Aufnehmen gedrückt halten',
      excludeSemantics: true,
      // Screen readers cannot hold: their activation toggles recording.
      onTap:
          () =>
              ref
                  .read(voiceCommandControllerProvider.notifier)
                  .toggleForAccessibility(),
      child: Tooltip(
        message: 'Mikrofon gedrückt halten',
        child: Listener(
          key: const Key('capture-mic'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: SizedBox(
            width: kCaptureMicDiameter + 24,
            height: kCaptureMicDiameter + 24,
            child: Center(
              child: AnimatedBuilder(
                animation: Listenable.merge([_hold, _pulse]),
                builder: (context, _) {
                  final pulse = reduceMotion || !recording ? 0.0 : _pulse.value;
                  final scale = 1 + 0.12 * Curves.easeInOut.transform(pulse);
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      if (recording)
                        Transform.scale(
                          key: const Key('capture-mic-pulse'),
                          scale: 1 + 0.35 * Curves.easeOut.transform(pulse),
                          child: Container(
                            width: kCaptureMicDiameter,
                            height: kCaptureMicDiameter,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.error.withValues(
                                alpha: 0.28 * (1 - pulse),
                              ),
                            ),
                          ),
                        ),
                      if (holding)
                        SizedBox(
                          key: const Key('capture-hold-progress'),
                          width: kCaptureMicDiameter + 10,
                          height: kCaptureMicDiameter + 10,
                          child: CircularProgressIndicator(
                            value: reduceMotion ? 1.0 : _hold.value,
                            strokeWidth: 4,
                            color: accent,
                            backgroundColor: accent.withValues(alpha: 0.15),
                          ),
                        ),
                      Transform.scale(
                        scale: scale,
                        child: Material(
                          color:
                              recording
                                  ? AppColors.error
                                  : AppColors.surfaceElevated,
                          shape: CircleBorder(
                            side: BorderSide(
                              color: (recording ? AppColors.error : accent)
                                  .withValues(alpha: 0.85),
                              width: 2,
                            ),
                          ),
                          elevation: recording ? 8 : 5,
                          shadowColor: (recording ? AppColors.error : accent)
                              .withValues(alpha: 0.45),
                          child: SizedBox(
                            width: kCaptureMicDiameter,
                            height: kCaptureMicDiameter,
                            child:
                                working
                                    ? Padding(
                                      padding: const EdgeInsets.all(26),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 3,
                                        color: accent,
                                      ),
                                    )
                                    : Icon(
                                      recording
                                          ? Icons.mic_rounded
                                          : Icons.mic_none_rounded,
                                      size: 38,
                                      color: recording ? Colors.white : accent,
                                    ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The reserved inline band between the World Card and the capture controls:
/// a pending state the instant the finger lifts, then the result, or one small
/// actionable message. It occupies layout space only while it has something to
/// say, so it can never cover a card control.
class VoiceFeedbackBand extends ConsumerWidget {
  const VoiceFeedbackBand({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(voiceCommandControllerProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final controller = ref.read(voiceCommandControllerProvider.notifier);
    final message = state.message;

    Widget? content;
    if (message != null &&
        state.phase != VoicePhase.holding &&
        state.phase != VoicePhase.startingRecording &&
        state.phase != VoicePhase.recording) {
      final color = switch (state.kind) {
        VoiceFeedbackKind.error => AppColors.error,
        VoiceFeedbackKind.success => AppColors.success,
        _ => AppColors.textPrimary,
      };
      content = Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
        child: Container(
          key: const Key('voice-feedback'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (state.kind == VoiceFeedbackKind.pending)
                    const Padding(
                      padding: EdgeInsets.only(right: 10),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Icon(
                        switch (state.kind) {
                          VoiceFeedbackKind.error =>
                            Icons.error_outline_rounded,
                          VoiceFeedbackKind.success =>
                            Icons.check_circle_rounded,
                          _ => Icons.info_outline_rounded,
                        },
                        size: 18,
                        color: color,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      message,
                      key: const Key('voice-feedback-text'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              if (state.phase == VoicePhase.awaitingConfirmation)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('voice-confirm'),
                        onPressed: controller.confirmPending,
                        child: const Text('Ja, ausführen'),
                      ),
                      TextButton(
                        key: const Key('voice-cancel'),
                        onPressed: controller.dismissFeedback,
                        child: const Text('Abbrechen'),
                      ),
                    ],
                  ),
                )
              else if (state.followUp != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      _FollowUpButton(followUp: state.followUp!),
                      TextButton(
                        key: const Key('voice-dismiss'),
                        onPressed: controller.dismissFeedback,
                        child: const Text('Schließen'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return AnimatedSize(
      duration: reduceMotion ? Duration.zero : Motion.fast,
      curve: Motion.standardCurve,
      alignment: Alignment.bottomCenter,
      child: content ?? const SizedBox(width: double.infinity),
    );
  }
}

class _FollowUpButton extends ConsumerWidget {
  const _FollowUpButton({required this.followUp});

  final VoiceFollowUp followUp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, action) = switch (followUp) {
      VoiceOpenAppSettings() => (
        'Einstellungen öffnen',
        () => ref.read(appSettingsOpenerProvider)(),
      ),
      VoiceOpenMealEdit() => (
        'Essen bearbeiten',
        () => showMealEditSheet(context),
      ),
      VoiceOpenKitchen() => (
        'Küche öffnen',
        () => openKitchenScreen<void>(context),
      ),
      VoiceOpenNutritionPreview(:final transcript) => (
        'Nährwerte schätzen',
        () => showAiLogSheet(context, initialTranscript: transcript),
      ),
      VoiceOpenFoodQueue(:final foods) => (
        foods.length == 1 ? 'Nährwerte prüfen' : 'Nährwerte prüfen (${foods.length})',
        () async {
          final remaining = await runFoodConfirmationQueue(context, foods);
          // Whatever was not saved (cancelled, or the estimate failed again)
          // stays on screen and can be reviewed again with the SAME keys.
          if (remaining.isNotEmpty) {
            ref
                .read(voiceCommandControllerProvider.notifier)
                .restoreOpenFoods(remaining);
          }
        },
      ),
      VoiceRefreshMeal() => (
        'Neu vorschlagen',
        () => ref.read(northstarMealControllerProvider.notifier).refreshMeal(),
      ),
    };
    return FilledButton.tonal(
      key: const Key('voice-follow-up'),
      onPressed: () async {
        ref.read(voiceCommandControllerProvider.notifier).dismissFeedback();
        await action();
      },
      child: Text(label),
    );
  }
}


/// One confirmation sheet per pending food, in order. Each saves ONLY its own
/// entry (never a shopping action). A cancelled sheet stops the queue. Returns
/// the foods that are still unsaved - never drops one.
Future<List<PendingFood>> runFoodConfirmationQueue(
  BuildContext context,
  List<PendingFood> foods, {
  Future<bool> Function(BuildContext, PendingFood)? openSheet,
}) async {
  final open =
      openSheet ??
      (BuildContext c, PendingFood f) => showAiLogSheet(
        c,
        initialTranscript: f.transcript,
        mealSlot: f.mealSlot,
        loggedAt: f.loggedAt,
        clientKey: f.clientKey,
      );
  for (var i = 0; i < foods.length; i++) {
    if (!context.mounted) return foods.sublist(i);
    final saved = await open(context, foods[i]);
    if (!saved) return foods.sublist(i);
  }
  return const [];
}

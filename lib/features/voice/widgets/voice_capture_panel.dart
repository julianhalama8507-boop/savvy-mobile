import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/audio_capture_controller.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/state/session_controller.dart';
import '../data/transcription_repository.dart';

/// The ONE reusable voice-input control: mic → record → stop/cancel →
/// `POST /ai/{ws}/transcribe` → transcript.
///
/// Every voice entry point (Ernährung AI log, Kitchen Audit, onboarding
/// Inventory Genesis) embeds this exact widget and only decides what to do
/// with the resulting transcript — feeding it into the EXISTING
/// domain-specific extraction (`nutrition-log-draft/extract` or
/// `kitchen-audit/extract`). There is no second recorder lifecycle and no
/// second transcription path.
///
/// Privacy: recording starts only on an explicit tap, is cancelled if the
/// app leaves the foreground, the audio is held in memory only, and neither
/// audio nor transcript is logged.
class VoiceCapturePanel extends ConsumerStatefulWidget {
  const VoiceCapturePanel({
    super.key,
    required this.onTranscript,
    this.idleLabel = 'Sprich deine Mahlzeit ein',
    this.idleHint = 'Tippe zum Aufnehmen, tippe erneut zum Beenden.',
    this.enabled = true,
  });

  /// Called once with a non-blank transcript after a successful
  /// transcription. Never called for a cancelled/failed/empty recording.
  final ValueChanged<String> onTranscript;
  final String idleLabel;
  final String idleHint;

  /// False while the owning sheet is already busy (e.g. running the
  /// extraction for the previous transcript).
  final bool enabled;

  @override
  ConsumerState<VoiceCapturePanel> createState() => _VoiceCapturePanelState();
}

class _VoiceCapturePanelState extends ConsumerState<VoiceCapturePanel>
    with WidgetsBindingObserver {
  bool _transcribing = false;
  String? _message;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel('voice panel disposed');
    super.dispose();
  }

  /// No background recording: leaving the foreground discards the take.
  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.hidden) {
      return;
    }
    final capture = ref.read(audioCaptureControllerProvider);
    if (capture.isRecording) {
      ref.read(audioCaptureControllerProvider.notifier).cancel();
      setState(
        () =>
            _message =
                'Die Aufnahme wurde abgebrochen, weil die App in den Hintergrund '
                'gewechselt ist.',
      );
    }
  }

  Future<void> _onMicTap() async {
    if (!widget.enabled || _transcribing) return;
    setState(() => _message = null);
    await ref.read(audioCaptureControllerProvider.notifier).start();
  }

  Future<void> _onStopTap() async {
    final audio =
        await ref.read(audioCaptureControllerProvider.notifier).stop();
    if (audio == null || !mounted) return;
    await _transcribe(audio);
  }

  Future<void> _onCancelTap() =>
      ref.read(audioCaptureControllerProvider.notifier).cancel();

  Future<void> _transcribe(RecordedAudio audio) async {
    if (_transcribing) return;
    final token = _cancelToken = CancelToken();
    setState(() {
      _transcribing = true;
      _message = null;
    });
    String? message;
    String? transcript;
    try {
      final result = await ref
          .read(transcriptionRepositoryProvider)
          .transcribe(
            ref.read(activeWorkspaceIdProvider),
            audio,
            cancelToken: token,
          );
      if (result.hasTranscript) {
        transcript = result.transcript.trim();
      } else if (result.isUnavailable) {
        message = switch (result.errorCode) {
          'ai_disabled' =>
            'Die Spracherkennung ist serverseitig nicht '
                'konfiguriert. Bitte tippe deine Eingabe.',
          'ai_timeout' =>
            'Die Spracherkennung hat nicht rechtzeitig '
                'geantwortet. Bitte versuche es erneut oder tippe deine '
                'Eingabe.',
          _ =>
            'Die Spracherkennung ist gerade nicht verfügbar. Bitte '
                'versuche es erneut oder tippe deine Eingabe.',
        };
      } else {
        message =
            'Ich konnte nichts verstehen. Bitte sprich noch einmal '
            'oder tippe deine Eingabe.';
      }
    } on ApiException catch (e) {
      if (e.isCancelled) return;
      message = e.message;
    } catch (_) {
      message = 'Die Sprachaufnahme konnte nicht verarbeitet werden.';
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
      if (mounted) setState(() => _transcribing = false);
    }
    if (!mounted) return;
    if (transcript != null) {
      widget.onTranscript(transcript);
    } else {
      setState(() => _message = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AudioCaptureState>(audioCaptureControllerProvider, (prev, next) {
      // The recorder stopped itself at the maximum duration.
      if (next.status == AudioCaptureStatus.finished) {
        final audio =
            ref.read(audioCaptureControllerProvider.notifier).consumeFinished();
        if (audio != null) _transcribe(audio);
      }
    });
    final capture = ref.watch(audioCaptureControllerProvider);
    final theme = Theme.of(context);

    if (capture.status == AudioCaptureStatus.unsupported) {
      return _Notice(
        icon: Icons.mic_off_rounded,
        text: 'Sprachaufnahme ist in der installierten App verfügbar.',
        color: AppColors.textMuted,
      );
    }

    final Widget body;
    if (_transcribing) {
      body = const _Working(label: 'Transkribiere …');
    } else if (capture.isRecording) {
      body = _Recording(
        elapsed: capture.elapsed,
        onStop: _onStopTap,
        onCancel: _onCancelTap,
      );
    } else if (capture.status == AudioCaptureStatus.requestingPermission ||
        capture.status == AudioCaptureStatus.stopping ||
        capture.status == AudioCaptureStatus.finished) {
      body = const _Working(label: 'Einen Moment …');
    } else {
      body = _IdleMic(
        label: widget.idleLabel,
        hint: widget.idleHint,
        enabled: widget.enabled,
        onTap: _onMicTap,
      );
    }

    final String? notice = switch (capture.status) {
      AudioCaptureStatus.permissionDenied =>
        'Der Mikrofon-Zugriff ist nicht erlaubt. Du kannst ihn in den '
            'Geräte-Einstellungen aktivieren – oder tippe deine Eingabe.',
      AudioCaptureStatus.error => capture.errorMessage,
      _ => _message,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        body,
        if (notice != null) ...[
          const SizedBox(height: 8),
          Text(
            notice,
            key: const ValueKey('voice-notice'),
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
          ),
        ],
      ],
    );
  }
}

class _IdleMic extends StatelessWidget {
  const _IdleMic({
    required this.label,
    required this.hint,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String hint;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: InkWell(
          key: const ValueKey('voice-mic-button'),
          borderRadius: BorderRadius.circular(16),
          onTap: enabled ? onTap : null,
          child: Ink(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: AppColors.accentGradient,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(
                    Icons.mic_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        hint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Recording extends StatelessWidget {
  const _Recording({
    required this.elapsed,
    required this.onStop,
    required this.onCancel,
  });

  final Duration elapsed;
  final VoidCallback onStop;
  final VoidCallback onCancel;

  static String _format(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString();
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.error),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.fiber_manual_record_rounded,
                size: 16,
                color: AppColors.error,
              ),
              const SizedBox(width: 8),
              Text('Aufnahme läuft', style: theme.textTheme.titleSmall),
              const Spacer(),
              Text(
                _format(elapsed),
                key: const ValueKey('voice-elapsed'),
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('voice-stop-button'),
            onPressed: onStop,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: AppColors.error,
            ),
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Stopp'),
          ),
          TextButton(
            key: const ValueKey('voice-cancel-button'),
            onPressed: onCancel,
            child: const Text('Abbrechen'),
          ),
        ],
      ),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            key: const ValueKey('voice-unsupported'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

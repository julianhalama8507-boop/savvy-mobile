import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'audio_recorder_backend.dart';
import 'wav_encoder.dart';

/// A finished, in-memory voice recording. The audio only ever lives in
/// memory for the duration of one transcription request — it is never
/// written to disk by Savvy and never stored.
@immutable
class RecordedAudio {
  const RecordedAudio({required this.bytes, required this.duration});

  /// A complete `RIFF/WAVE` file (see [encodePcm16AsWav]).
  final Uint8List bytes;
  final Duration duration;

  /// The real container type of [bytes] — matches the backend's magic-byte
  /// sniffing (`audio_validation.py`), so the declared type never disagrees
  /// with the actual bytes.
  String get mimeType => 'audio/wav';
  String get filename => 'voice.wav';

  // Never let the audio payload reach a log line.
  @override
  String toString() => 'RecordedAudio(${bytes.length} bytes, $duration)';
}

/// WHY a recording could not be started or used. A closed vocabulary for the
/// UI and for diagnostics - it never carries audio or any spoken content.
enum AudioCaptureFailure {
  /// The platform recorder could not be created / started.
  recorderInit,

  /// The operating system refused the audio session (the microphone is held
  /// by a call or another app, or the session could not be configured).
  audioSession,

  /// The recorder delivered a stream error while recording.
  streamFailed,

  /// Nothing usable was captured (released too early, or no audio arrived).
  emptyRecording,
}

/// Result of asking for the microphone before a recording.
enum MicrophonePermission {
  /// Already granted earlier - no system dialog was shown.
  granted,

  /// Granted just now through the system dialog. The dialog took the touch
  /// that started the request, so a hold-to-talk gesture is over.
  grantedAfterPrompt,
  denied,
  unsupported,
}

/// Classifies a recorder start error without reading anything but the
/// platform's own error text (which names the failed audio-session call).
AudioCaptureFailure classifyRecorderStartError(Object error) {
  final text =
      error is PlatformException
          ? '${error.code} ${error.message ?? ''} ${error.details ?? ''}'
          : error.toString();
  const sessionMarkers = [
    'AVAudioSession',
    'setCategory',
    'setActive',
    'setPreferredSampleRate',
    'setPreferredInput',
    'setPrefersNoInterruptions',
    'setAllowHaptics',
    'AudioFocus',
  ];
  return sessionMarkers.any(text.contains)
      ? AudioCaptureFailure.audioSession
      : AudioCaptureFailure.recorderInit;
}

enum AudioCaptureStatus {
  idle,
  requestingPermission,
  recording,
  stopping,

  /// A recording ended on its own (max duration) and awaits pickup via
  /// [AudioCaptureController.consumeFinished].
  finished,
  permissionDenied,
  unsupported,
  error,
}

@immutable
class AudioCaptureState {
  const AudioCaptureState({
    required this.status,
    this.elapsed = Duration.zero,
    this.errorMessage,
    this.failure,
    this.audio,
  });

  final AudioCaptureStatus status;
  final Duration elapsed;
  final String? errorMessage;

  /// Set together with [AudioCaptureStatus.error]: what exactly failed.
  final AudioCaptureFailure? failure;
  final RecordedAudio? audio;

  bool get isRecording => status == AudioCaptureStatus.recording;

  AudioCaptureState copyWith({
    AudioCaptureStatus? status,
    Duration? elapsed,
    String? errorMessage,
  }) => AudioCaptureState(
    status: status ?? this.status,
    elapsed: elapsed ?? this.elapsed,
    errorMessage: errorMessage,
  );
}

/// The platform recorder. Overridden with a fake in tests.
final audioRecorderBackendProvider = Provider.autoDispose<AudioRecorderBackend>(
  (ref) {
    final backend = RecordPackageBackend();
    ref.onDispose(() => unawaited(backend.dispose()));
    return backend;
  },
);

/// Owns ONE microphone recording at a time: permission → start → stop /
/// cancel → cleanup. Every voice entry point in the app (Ernährung,
/// Kitchen Audit, onboarding Inventory Genesis) goes through this single
/// controller via `VoiceCapturePanel` — there is no second recorder
/// lifecycle anywhere.
///
/// Privacy rules enforced here:
///  * recording only starts from an explicit [start] call (a user tap),
///    permission is requested only then — never at app startup;
///  * there is no background recording — the caller cancels on app pause
///    and this controller cancels on dispose;
///  * audio lives in memory only and every exit path (stop, cancel, error,
///    dispose) drops the buffer;
///  * neither audio bytes nor transcripts are ever logged.
class AudioCaptureController extends AutoDisposeNotifier<AudioCaptureState> {
  /// Hard cap. 16 kHz mono PCM16 is 32 kB/s, so this stays well below the
  /// backend's `voice_audio_max_bytes` (10 MiB).
  static const Duration maxDuration = Duration(seconds: 90);

  /// Anything shorter is a mis-tap, not speech.
  static const Duration minDuration = Duration(milliseconds: 700);

  static const Duration _tickInterval = Duration(milliseconds: 250);

  // PCM16: 2 bytes per sample.
  static const int _bytesPerSecond = kVoiceSampleRate * kVoiceChannels * 2;

  late AudioRecorderBackend _backend;
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _subscription;
  Completer<void>? _streamDone;
  Timer? _ticker;
  int _ticks = 0;
  bool _busy = false;
  bool _streamFailed = false;
  bool _disposed = false;

  @override
  AudioCaptureState build() {
    _backend = ref.watch(audioRecorderBackendProvider);
    ref.onDispose(_onDispose);
    return AudioCaptureState(
      status:
          _backend.isSupported
              ? AudioCaptureStatus.idle
              : AudioCaptureStatus.unsupported,
    );
  }

  void _onDispose() {
    _disposed = true;
    _ticker?.cancel();
    final wasRecording = _ticker != null || _subscription != null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _pcm.clear();
    if (wasRecording) unawaited(_backend.cancel());
  }

  bool get _canStart =>
      !_busy &&
      (state.status == AudioCaptureStatus.idle ||
          state.status == AudioCaptureStatus.permissionDenied ||
          state.status == AudioCaptureStatus.error);

  /// Asks for the microphone WITHOUT starting a recording, and reports whether
  /// the system dialog had to be shown. Only ever called from an explicit user
  /// action on the mic. A hold-to-talk caller needs the distinction: the
  /// dialog swallows the gesture, so recording right behind it would capture
  /// with no finger on the button.
  Future<MicrophonePermission> ensurePermission() async {
    if (!_backend.isSupported) return MicrophonePermission.unsupported;
    if (await _backend.hasPermission(request: false)) {
      return MicrophonePermission.granted;
    }
    final granted = await _backend.hasPermission(request: true);
    return granted
        ? MicrophonePermission.grantedAfterPrompt
        : MicrophonePermission.denied;
  }

  /// Explicit user tap on the mic. Ignores re-entrant calls (double tap).
  Future<void> start() async {
    if (!_canStart) return;
    _busy = true;
    state = const AudioCaptureState(
      status: AudioCaptureStatus.requestingPermission,
    );
    try {
      final granted = await _backend.hasPermission(request: true);
      if (_disposed) return;
      if (!granted) {
        state = const AudioCaptureState(
          status: AudioCaptureStatus.permissionDenied,
        );
        return;
      }

      final stream = await _backend.startPcmStream();
      if (_disposed) {
        unawaited(_backend.cancel());
        return;
      }
      _pcm.clear();
      _streamFailed = false;
      final done = _streamDone = Completer<void>();
      _subscription = stream.listen(
        _pcm.add,
        onError: (Object _) => _streamFailed = true,
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );
      _ticks = 0;
      _ticker = Timer.periodic(_tickInterval, _onTick);
      state = const AudioCaptureState(status: AudioCaptureStatus.recording);
    } catch (error) {
      await _teardown(cancelBackend: true);
      if (_disposed) return;
      final failure = classifyRecorderStartError(error);
      state = AudioCaptureState(
        status: AudioCaptureStatus.error,
        failure: failure,
        errorMessage:
            failure == AudioCaptureFailure.audioSession
                ? 'Das Mikrofon ist gerade belegt (zum Beispiel durch einen '
                    'Anruf oder eine andere App). Bitte versuche es gleich '
                    'noch einmal.'
                : 'Die Aufnahme konnte nicht gestartet werden.',
      );
    } finally {
      _busy = false;
    }
  }

  void _onTick(Timer _) {
    if (_disposed || state.status != AudioCaptureStatus.recording) return;
    _ticks++;
    final elapsed = _tickInterval * _ticks;
    if (elapsed >= maxDuration) {
      unawaited(_finish(auto: true));
      return;
    }
    state = state.copyWith(elapsed: elapsed, status: state.status);
  }

  /// Explicit stop. Returns the finished recording, or null when nothing
  /// usable was captured (state then carries the reason).
  Future<RecordedAudio?> stop() async {
    if (_busy || state.status != AudioCaptureStatus.recording) return null;
    return _finish(auto: false);
  }

  Future<RecordedAudio?> _finish({required bool auto}) async {
    if (_busy) return null;
    _busy = true;
    _ticker?.cancel();
    state = AudioCaptureState(
      status: AudioCaptureStatus.stopping,
      elapsed: _tickInterval * _ticks,
    );
    try {
      await _backend.stop();
      await _streamDone?.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      final failed = _streamFailed;
      final pcm = _pcm.takeBytes();
      await _teardown(cancelBackend: false);
      if (_disposed) return null;

      if (failed) {
        state = const AudioCaptureState(
          status: AudioCaptureStatus.error,
          failure: AudioCaptureFailure.streamFailed,
          errorMessage:
              'Die Aufnahme ist fehlgeschlagen. Bitte versuche es '
              'erneut.',
        );
        return null;
      }
      final minBytes =
          kVoiceSampleRate *
          kVoiceChannels *
          2 *
          minDuration.inMilliseconds ~/
          1000;
      if (pcm.length < minBytes) {
        state = const AudioCaptureState(
          status: AudioCaptureStatus.error,
          failure: AudioCaptureFailure.emptyRecording,
          errorMessage:
              'Die Aufnahme war zu kurz. Halte die Aufnahme '
              'während du sprichst.',
        );
        return null;
      }

      final duration = Duration(
        microseconds:
            pcm.length * Duration.microsecondsPerSecond ~/ _bytesPerSecond,
      );
      final audio = RecordedAudio(
        bytes: encodePcm16AsWav(
          pcm,
          sampleRate: kVoiceSampleRate,
          channels: kVoiceChannels,
        ),
        duration: duration,
      );
      state =
          auto
              ? AudioCaptureState(
                status: AudioCaptureStatus.finished,
                elapsed: duration,
                audio: audio,
              )
              : const AudioCaptureState(status: AudioCaptureStatus.idle);
      return audio;
    } catch (_) {
      await _teardown(cancelBackend: true);
      if (_disposed) return null;
      state = const AudioCaptureState(
        status: AudioCaptureStatus.error,
        failure: AudioCaptureFailure.streamFailed,
        errorMessage:
            'Die Aufnahme ist fehlgeschlagen. Bitte versuche es '
            'erneut.',
      );
      return null;
    } finally {
      _busy = false;
    }
  }

  /// Explicit cancel (or app-backgrounding): discards everything captured
  /// so far. Nothing is transcribed, nothing is kept.
  Future<void> cancel() async {
    if (_busy || state.status != AudioCaptureStatus.recording) return;
    _busy = true;
    try {
      await _teardown(cancelBackend: true);
      if (_disposed) return;
      state = const AudioCaptureState(status: AudioCaptureStatus.idle);
    } finally {
      _busy = false;
    }
  }

  /// Picks up a recording that ended on its own at [maxDuration].
  RecordedAudio? consumeFinished() {
    final audio = state.audio;
    if (state.status != AudioCaptureStatus.finished || audio == null) {
      return null;
    }
    state = const AudioCaptureState(status: AudioCaptureStatus.idle);
    return audio;
  }

  /// Clears a shown error/permission message back to idle.
  void dismissMessage() {
    if (_busy) return;
    if (state.status == AudioCaptureStatus.error ||
        state.status == AudioCaptureStatus.permissionDenied) {
      state = const AudioCaptureState(status: AudioCaptureStatus.idle);
    }
  }

  Future<void> _teardown({required bool cancelBackend}) async {
    _ticker?.cancel();
    _ticker = null;
    _ticks = 0;
    final sub = _subscription;
    _subscription = null;
    _streamDone = null;
    _pcm.clear();
    // Not awaited: a cancelled subscription delivers nothing more and the
    // buffer is already cleared, so there is nothing to wait for.
    unawaited(sub?.cancel());
    if (cancelBackend) {
      try {
        await _backend.cancel();
      } catch (_) {
        // The recorder is already unusable; nothing left to release.
      }
    }
  }
}

final audioCaptureControllerProvider =
    AutoDisposeNotifierProvider<AudioCaptureController, AudioCaptureState>(
      AudioCaptureController.new,
    );

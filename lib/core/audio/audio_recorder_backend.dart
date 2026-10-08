import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

/// Sample rate/channel layout of every voice recording. 16 kHz mono PCM16 is
/// what speech-to-text models expect; anything higher only inflates the
/// upload (32 kB/s here, so [AudioCaptureController.maxDuration] stays far
/// below the backend's `voice_audio_max_bytes`).
const int kVoiceSampleRate = 16000;
const int kVoiceChannels = 1;

/// The ONE seam between Savvy and a platform microphone.
///
/// Everything that needs a recorder (see `AudioCaptureController`) talks to
/// this interface, so widget/controller tests run with a fake and never need
/// a real microphone or a platform channel. This layer never touches the
/// network and never calls an AI provider — it only hands back raw PCM16
/// bytes.
abstract class AudioRecorderBackend {
  /// False where the platform recorder cannot be used honestly (Flutter
  /// Web in this release). The UI must show an explanation instead of a
  /// microphone control in that case.
  bool get isSupported;

  /// Checks (and, when [request] is true, asks for) microphone permission.
  /// Only ever called in response to an explicit user tap on the mic.
  Future<bool> hasPermission({required bool request});

  /// Starts capturing and returns the PCM16 (little-endian, 16 kHz, mono)
  /// byte stream. The stream completes after [stop] or [cancel].
  Future<Stream<Uint8List>> startPcmStream();

  Future<void> stop();

  Future<void> cancel();

  Future<void> dispose();
}

/// [AudioRecorderBackend] backed by the `record` package (Android + iOS).
///
/// PCM is captured through `startStream` — held in memory only — rather
/// than a file recording, so there is no temporary audio file that could
/// outlive the request (success, failure and cancel all simply drop the
/// buffer). The `AudioRecorder` is created lazily so merely constructing
/// this backend never touches a platform channel.
class RecordPackageBackend implements AudioRecorderBackend {
  RecordPackageBackend([AudioRecorder? recorder]) : _recorder = recorder;

  AudioRecorder? _recorder;

  AudioRecorder get _rec => _recorder ??= AudioRecorder();

  @override
  bool get isSupported => !kIsWeb;

  @override
  Future<bool> hasPermission({required bool request}) =>
      _rec.hasPermission(request: request);

  @override
  Future<Stream<Uint8List>> startPcmStream() => _rec.startStream(
    const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: kVoiceSampleRate,
      numChannels: kVoiceChannels,
      // A voice input is one short take that the user ends themselves. The
      // plugin default (`pause`) pauses the capture engine on ANY audio
      // session interruption notice and never resumes it - on iOS such a
      // notice can also arrive late, for an interruption that happened while
      // the app was suspended, which leaves a silently paused recording
      // ("too short"). `none` keeps the take running; a real interruption
      // simply ends the audio that is delivered.
      audioInterruption: AudioInterruptionMode.none,
    ),
  );

  @override
  Future<void> stop() async {
    await _recorder?.stop();
  }

  @override
  Future<void> cancel() async {
    await _recorder?.cancel();
  }

  @override
  Future<void> dispose() async {
    final recorder = _recorder;
    _recorder = null;
    await recorder?.dispose();
  }
}

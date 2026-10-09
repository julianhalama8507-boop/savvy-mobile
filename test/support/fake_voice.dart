import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/core/audio/audio_recorder_backend.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';

/// A recorder seam double — no microphone, no platform channel. Tests push
/// PCM through [emitSeconds] and observe exactly which lifecycle calls the
/// controller made.
class FakeAudioRecorderBackend implements AudioRecorderBackend {
  FakeAudioRecorderBackend({
    this.supported = true,
    this.permissionGranted = true,
  });

  bool supported;
  bool permissionGranted;

  /// What a silent permission CHECK (`request: false`) answers. `null` = the
  /// same as [permissionGranted]. Set to `false` with [permissionGranted]
  /// `true` to model "not asked yet - the system dialog grants it".
  bool? alreadyGranted;

  /// When set, [startPcmStream] throws it (recorder failure at start).
  Object? failStartWith;

  /// When set, [hasPermission] waits on it — holds a request "in flight".
  Completer<void>? permissionGate;

  final List<bool> permissionRequests = [];
  int startCount = 0;
  int stopCount = 0;
  int cancelCount = 0;
  int disposeCount = 0;

  StreamController<Uint8List>? _stream;

  @override
  bool get isSupported => supported;

  @override
  Future<bool> hasPermission({required bool request}) async {
    if (!request) return alreadyGranted ?? permissionGranted;
    permissionRequests.add(request);
    await permissionGate?.future;
    return permissionGranted;
  }

  @override
  Future<Stream<Uint8List>> startPcmStream() async {
    startCount++;
    final failure = failStartWith;
    if (failure != null) throw failure;
    final controller = StreamController<Uint8List>();
    _stream = controller;
    return controller.stream;
  }

  /// Pushes [seconds] of silence-as-PCM16 (16 kHz mono = 32 000 B/s).
  void emitSeconds(double seconds) {
    final bytes = Uint8List((32000 * seconds).round());
    _stream!.add(bytes);
  }

  /// Delivers a recorder-side stream error.
  void emitError() => _stream!.addError(StateError('recorder failure'));

  @override
  Future<void> stop() async {
    stopCount++;
    // Not awaited: closing a StreamController resolves outside the widget
    // test's fake-async zone; the listener's onDone still fires.
    unawaited(_stream?.close());
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
    unawaited(_stream?.close());
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

/// `POST /ai/{ws}/transcribe` double.
class FakeTranscriptionRepository implements TranscriptionRepository {
  TranscriptionResult? nextResult;
  Object? failWith;

  /// When set, [transcribe] waits on it — holds the upload "in flight".
  Completer<void>? gate;

  final List<RecordedAudio> uploaded = [];
  final List<String> workspaces = [];

  @override
  Future<TranscriptionResult> transcribe(
    String workspaceId,
    RecordedAudio audio, {
    CancelToken? cancelToken,
  }) async {
    workspaces.add(workspaceId);
    uploaded.add(audio);
    await gate?.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return nextResult ??
        const TranscriptionResult(
          transcript: 'Ich hatte 250 Gramm Skyr.',
          status: 'ok',
          provider: 'openai',
          degraded: false,
          requestId: 'req-transcribe',
        );
  }
}

TranscriptionResult okTranscript(String text) => TranscriptionResult(
  transcript: text,
  status: 'ok',
  provider: 'openai',
  degraded: false,
  requestId: 'req-transcribe',
);

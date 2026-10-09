import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/audio_capture_controller.dart';
import '../../../core/network/api_client.dart';

/// Response of `POST /ai/{workspace_id}/transcribe`
/// (`savvy/domain/ai/schemas.py::TranscribeOut`).
///
/// [status] `'unavailable'` always carries an empty [transcript] — the
/// backend has no local fallback for speech-to-text, so an unavailable
/// provider is surfaced as exactly that, never as guessed text.
@immutable
class TranscriptionResult {
  const TranscriptionResult({
    required this.transcript,
    required this.status,
    required this.provider,
    required this.degraded,
    required this.requestId,
    this.errorCode,
    this.model,
  });

  final String transcript;

  /// `'ok'` | `'unavailable'`.
  final String status;
  final String provider;
  final bool degraded;
  final String? errorCode;
  final String? model;
  final String requestId;

  bool get isUnavailable => status == 'unavailable';

  /// Speech was transcribed into something usable. An `'ok'` response with
  /// blank text is a genuine "nothing intelligible was said".
  bool get hasTranscript => status == 'ok' && transcript.trim().isNotEmpty;

  /// Same strictness as the other AI Gateway results: a 200 response
  /// missing a required field is malformed and is rejected rather than
  /// silently treated as "ok".
  factory TranscriptionResult.fromJson(Map<String, dynamic> json) {
    final transcript = json['transcript'];
    final status = json['status'];
    final provider = json['provider'];
    final degraded = json['degraded'];
    final requestId = json['request_id'];
    if (transcript is! String ||
        status is! String ||
        provider is! String ||
        degraded is! bool ||
        requestId is! String) {
      throw const FormatException(
        'TranscriptionResult: malformed transcription response — a '
        'required field was missing or had the wrong type.',
      );
    }
    return TranscriptionResult(
      transcript: transcript,
      status: status,
      provider: provider,
      degraded: degraded,
      errorCode: json['error_code'] as String?,
      model: json['model'] as String?,
      requestId: requestId,
    );
  }

  // The transcript is user speech — keep it out of log lines.
  @override
  String toString() =>
      'TranscriptionResult(status: $status, '
      'provider: $provider, degraded: $degraded, requestId: $requestId)';
}

/// The single client for `POST /ai/{workspace_id}/transcribe` — the shared
/// transcription primitive behind every voice entry point. The audio goes
/// to Savvy's own backend AI gateway (never to a provider directly); the
/// backend reads it into memory for the one request and discards it.
class TranscriptionRepository {
  const TranscriptionRepository(this._client);

  final ApiClient _client;

  /// The upload of a whole recording plus its transcription takes longer than
  /// an ordinary JSON call. This budget sits ABOVE the backend's own
  /// speech-to-text budget (20 s), so a slow provider comes back as the
  /// backend's structured `ai_timeout` answer instead of a client-side
  /// timeout that says nothing about the cause.
  static const Duration receiveTimeout = Duration(seconds: 30);

  Future<TranscriptionResult> transcribe(
    String workspaceId,
    RecordedAudio audio, {
    CancelToken? cancelToken,
  }) async {
    final json = await _client.postMultipartFile(
      '/ai/$workspaceId/transcribe',
      bytes: audio.bytes,
      filename: audio.filename,
      contentType: audio.mimeType,
      cancelToken: cancelToken,
      receiveTimeout: receiveTimeout,
    );
    return TranscriptionResult.fromJson(json);
  }
}

final transcriptionRepositoryProvider = Provider<TranscriptionRepository>(
  (ref) => TranscriptionRepository(ref.watch(apiClientProvider)),
);

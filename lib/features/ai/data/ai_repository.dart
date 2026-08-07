import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../models/ai_models.dart';

/// Repository for the AI Gateway (SPEC-007).
///
/// Endpoints (`savvy/api/v1/routers/ai.py`):
///  * `POST /ai/{ws}/chat`    — one question, one answer
///  * `GET  /ai/{ws}/status`  — is the gateway configured, how much quota is left
///
/// ## What is deliberately absent
///
/// No OpenAI package in `pubspec.yaml`. No API key, in this file or any
/// other. No base URL pointing anywhere except Savvy's own backend. The
/// client cannot reach a model provider even if someone tried — the only
/// AI-capable address it knows is our own API.
///
/// The client also cannot choose the model, the token ceiling or the system
/// prompt. Those are server config, because they are the parts that cost
/// money and a repackaged APK must not be able to raise the bill.
class AiRepository {
  const AiRepository(this._client);

  final ApiClient _client;

  /// Sends one message to the gateway.
  ///
  /// [cancelToken] is not optional in practice — the controller always
  /// supplies one so an abandoned screen does not leave a paid request
  /// running with nobody to read it.
  ///
  /// Throws [AiError] (never a raw [ApiException]) so callers get a typed
  /// reason they can branch on.
  Future<AiChatReply> chat(
    String workspaceId,
    String message, {
    CancelToken? cancelToken,
  }) async {
    try {
      final json = await _client.postObject(
        '/ai/$workspaceId/chat',
        body: {'message': message},
        cancelToken: cancelToken,
      );
      return AiChatReply.fromJson(json);
    } on ApiException catch (e) {
      throw AiError.fromApiException(e, e.detail);
    }
  }

  /// Whether the backend has an LLM configured, plus the remaining quota.
  ///
  /// Never throws for a missing gateway: an unconfigured backend is a normal
  /// state, not an error, and the caller should simply not render the AI
  /// affordance. Genuine transport failures still propagate.
  Future<AiStatus> fetchStatus(String workspaceId,
      {CancelToken? cancelToken}) async {
    try {
      final json = await _client.getObject(
        '/ai/$workspaceId/status',
        cancelToken: cancelToken,
      );
      return AiStatus.fromJson(json);
    } on ApiException catch (e) {
      throw AiError.fromApiException(e, e.detail);
    }
  }
}

final aiRepositoryProvider = Provider<AiRepository>(
  (ref) => AiRepository(ref.watch(apiClientProvider)),
);

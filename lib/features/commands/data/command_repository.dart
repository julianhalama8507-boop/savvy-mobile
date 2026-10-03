import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/command_models.dart';

/// Backend access for the universal command layer.
///
///  * `POST /ai/{ws}/command-intent/extract` — transcript in, interpreted
///    intent + deterministic preparation out (read-only on the backend).
///  * `POST /commands/{ws}/execute` — structured command only; the body never
///    contains the transcript, audio or raw AI output.
class CommandRepository {
  const CommandRepository(this._client);

  final ApiClient _client;

  Future<CommandIntentExtractionResult> extractIntent(
    String workspaceId, {
    required String transcript,
    required CommandContext context,
  }) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/command-intent/extract',
      body: {'transcript': transcript, 'context': context.toJson()},
    );
    return CommandIntentExtractionResult.fromJson(json);
  }

  Future<CommandExecutionResult> execute(
    String workspaceId,
    CommandExecuteRequest request,
  ) async {
    final json = await _client.postObject(
      '/commands/$workspaceId/execute',
      body: request.toJson(),
    );
    return CommandExecutionResult.fromJson(json);
  }
}

final commandRepositoryProvider = Provider<CommandRepository>(
  (ref) => CommandRepository(ref.watch(apiClientProvider)),
);

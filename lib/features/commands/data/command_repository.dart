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

  /// Several interpreted actions from ONE final transcript (read-only).
  Future<CommandBatchExtractionResult> extractBatch(
    String workspaceId, {
    required String transcript,
    required CommandContext context,
  }) async {
    final json = await _client.postObject(
      '/ai/$workspaceId/command-batch/extract',
      body: {'transcript': transcript, 'context': context.toJson()},
    );
    return CommandBatchExtractionResult.fromJson(json);
  }

  /// Executes the actions in order under one stable `batchKey`; re-sending the
  /// identical batch replays what ran and runs only the rest.
  Future<CommandBatchExecutionResult> executeBatch(
    String workspaceId, {
    required String batchKey,
    required List<CommandBatchAction> actions,
    required CommandContext context,
  }) async {
    final json = await _client.postObject(
      '/commands/$workspaceId/execute-batch',
      body: {
        'batch_key': batchKey,
        'source': CommandSource.voice.wire,
        'actions': [
          for (final a in actions)
            {'intent': a.intent.toJson(), 'context': context.toJson()},
        ],
      },
    );
    return CommandBatchExecutionResult.fromJson(json);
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

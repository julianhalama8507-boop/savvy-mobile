import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';

Map<String, dynamic> projectionItemJson({
  String key = 'reis:g',
  String name = 'Reis',
  double buy = 500,
  String unit = 'g',
  double? packageSize = 500,
  int? packages = 1,
  double? pricePerUnit,
  double? totalPrice,
  String urgency = 'today',
  bool household = false,
  List<Map<String, dynamic>>? allocations,
  String? foodClassification,
}) => {
  'projection_key': key,
  'product_key': key.split(':').first,
  'display_name': name,
  'dimension': 'mass',
  'unit': unit,
  'required_amount': buy,
  'inventory_covered_amount': 0.0,
  'remaining_amount': buy,
  'buy_amount': buy,
  'package_size': packageSize,
  'package_unit': packageSize == null ? null : unit,
  'packages_to_buy': packages,
  'estimated_price_per_unit': pricePerUnit,
  'estimated_total_price': totalPrice,
  'earliest_needed_by': null,
  'urgency': urgency,
  'household_tag': household,
  'food_classification': foodClassification,
  'allocations':
      allocations ??
      [
        {'need_id': 'need-$key', 'owner_id': 7, 'amount': buy, 'unit': unit},
      ],
};

Map<String, dynamic> projectionJson({
  String scope = 'personal',
  List<Map<String, dynamic>> items = const [],
  double? total,
  bool complete = true,
  Map<String, dynamic>? timing,
}) => {
  'workspace_id': 'ws-1',
  'scope': scope,
  'generated_at': '2026-10-03T10:00:00Z',
  'items': items,
  'total_estimated_cost': total,
  'estimated_cost_complete': complete,
  'open_need_count': items.length,
  'household_member_count': 1,
  if (timing != null) 'shopping_timing': timing,
};

class FakeNorthstarRepository implements NorthstarShoppingRepository {
  final List<NorthstarShoppingScope> fetchedScopes = [];
  final List<NorthstarFinishRequest> finishRequests = [];

  Future<Map<String, dynamic>> Function(NorthstarShoppingScope scope) onFetch =
      (scope) async => projectionJson(scope: scope.wire);
  Future<Map<String, dynamic>> Function(NorthstarFinishRequest request)
  onFinish =
      (request) async => {
        'inventory_item_ids': [1],
        'fulfilments': <dynamic>[],
        'replayed': false,
      };

  @override
  Future<NorthstarShoppingProjection> fetchProjection(
    String workspaceId,
    NorthstarShoppingScope scope,
  ) async {
    fetchedScopes.add(scope);
    return NorthstarShoppingProjection.fromJson(await onFetch(scope));
  }

  @override
  Future<NorthstarFinishResult> finishShopping(
    String workspaceId,
    NorthstarFinishRequest request,
  ) async {
    finishRequests.add(request);
    return NorthstarFinishResult.fromJson(await onFinish(request));
  }

  /// Every Quick Add request that reached the "backend" (workspace, item,
  /// amount, unit, idempotency key, estimate).
  final List<Map<String, Object?>> manualNeedRequests = [];

  /// Decides the answer of a Quick Add; throw to simulate a failure/timeout.
  Future<Map<String, dynamic>> Function(Map<String, Object?> request)
  onCreateManualNeed =
      (request) async => {
        'id': 'need-${request['idempotencyKey']}',
        'product_key': 'milch',
        'display_name': request['itemName'],
        'amount': request['amount'],
        'unit': request['unit'],
        'owner_id': null,
        'visibility_tag': 'household',
        'estimated_total_price': request['estimatedTotalPrice'],
        'replayed': false,
      };

  @override
  Future<NorthstarManualNeed> createManualNeed(
    String workspaceId, {
    required String itemName,
    required double amount,
    required String unit,
    required String idempotencyKey,
    double? estimatedTotalPrice,
  }) async {
    final request = <String, Object?>{
      'workspaceId': workspaceId,
      'itemName': itemName,
      'amount': amount,
      'unit': unit,
      'idempotencyKey': idempotencyKey,
      'estimatedTotalPrice': estimatedTotalPrice,
    };
    manualNeedRequests.add(request);
    return NorthstarManualNeed.fromJson(await onCreateManualNeed(request));
  }
}

Map<String, dynamic> preparationJson({
  String status = 'ready',
  String nextAction = 'execute',
}) => {
  'status': status,
  'next_action': nextAction,
  'resolution_reason': null,
  'target': <String, dynamic>{},
};

Map<String, dynamic> extractionJson({
  String intentType = 'add_shopping_item',
  String status = 'ready',
  String nextAction = 'execute',
}) => {
  'status': 'ok',
  'intent': {
    'intent_type': intentType,
    'confidence': 'high',
    'item_name': 'Milch',
    'amount': null,
    'unit': null,
  },
  'preparation': preparationJson(status: status, nextAction: nextAction),
  'provider': 'openai',
  'degraded': false,
  'error_code': null,
  'model': 'm',
  'request_id': 'r',
};

class FakeCommandRepository implements CommandRepository {
  final List<({String transcript, CommandContext context})> extracted = [];
  final List<CommandExecuteRequest> executed = [];

  Future<Map<String, dynamic>> Function(String transcript) onExtract =
      (_) async => extractionJson();
  Future<Map<String, dynamic>> Function(CommandExecuteRequest request)
  onExecute =
      (_) async => {
        'executed': true,
        'replayed': false,
        'preparation': preparationJson(),
      };

  @override
  Future<CommandIntentExtractionResult> extractIntent(
    String workspaceId, {
    required String transcript,
    required CommandContext context,
  }) async {
    extracted.add((transcript: transcript, context: context));
    return CommandIntentExtractionResult.fromJson(await onExtract(transcript));
  }

  /// Default: the single-intent extraction, wrapped as a one-action batch.
  @override
  Future<CommandBatchExtractionResult> extractBatch(
    String workspaceId, {
    required String transcript,
    required CommandContext context,
  }) async {
    if (batchOverride != null) return batchOverride!;
    final single = await extractIntent(
      workspaceId,
      transcript: transcript,
      context: context,
    );
    return CommandBatchExtractionResult(
      available: single.available,
      actions: [
        if (single.intent != null && single.preparation != null)
          CommandBatchAction(
            intent: single.intent!,
            preparation: single.preparation!,
          ),
      ],
      degraded: single.degraded,
      errorCode: single.errorCode,
      provider: single.provider,
    );
  }

  final List<List<CommandBatchAction>> batchesExecuted = [];
  CommandBatchExtractionResult? batchOverride;
  Future<CommandBatchExecutionResult> Function(List<CommandBatchAction>)?
  onExecuteBatch;

  @override
  Future<CommandBatchExecutionResult> executeBatch(
    String workspaceId, {
    required String batchKey,
    required List<CommandBatchAction> actions,
    required CommandContext context,
  }) async {
    batchesExecuted.add(actions);
    return onExecuteBatch != null
        ? onExecuteBatch!(actions)
        : CommandBatchExecutionResult(
          results: [
            for (var i = 0; i < actions.length; i++)
              CommandBatchActionOutcome(index: i, outcome: 'applied'),
          ],
          allDone: true,
        );
  }

  @override
  Future<CommandExecutionResult> execute(
    String workspaceId,
    CommandExecuteRequest request,
  ) async {
    executed.add(request);
    return CommandExecutionResult.fromJson(await onExecute(request));
  }
}

ApiException serverError([String message = 'Server nicht erreichbar']) =>
    ApiException(message: message, statusCode: 500);

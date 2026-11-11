/// Structured command contracts (backend Phase 4).
///
/// The AI only INTERPRETS; the deterministic backend preparation decides what
/// may happen. Parsing is strict — an unknown enum value throws a
/// [FormatException] so the UI never guesses what an unknown status means.
/// The execute request deliberately has no transcript, audio or raw AI JSON.
library;

T _enum<T>(
  Iterable<T> values,
  String Function(T) wire,
  Object? raw,
  String what,
) {
  for (final v in values) {
    if (wire(v) == raw) return v;
  }
  throw FormatException('Unknown $what: $raw');
}

enum CommandSurface {
  dashboard('dashboard'),
  shopping('shopping'),
  finance('finance'),
  settings('settings');

  const CommandSurface(this.wire);
  final String wire;
}

enum CommandSource {
  voice('voice'),
  text('text'),
  ui('ui');

  const CommandSource(this.wire);
  final String wire;
}

enum CommandIntentType {
  logSnack('log_snack'),
  replaceIngredient('replace_ingredient'),
  changeMeal('change_meal'),
  rejectRecipe('reject_recipe'),
  addShoppingItem('add_shopping_item'),
  removeShoppingItem('remove_shopping_item'),

  /// "Setze Milch auf 3 Liter": replaces the amount of an item already listed.
  setShoppingQuantity('set_shopping_quantity'),
  correctInventory('correct_inventory'),
  setPreference('set_preference'),
  markMealDone('mark_meal_done'),

  /// "Ich brauche Pfeffer" / "Pfeffer ist leer": a pantry product (spice,
  /// small pantry item) is missing - it goes on the shopping list as ONE
  /// container, with no amount to state.
  markPantryMissing('mark_pantry_missing'),
  unsupported('unsupported');

  const CommandIntentType(this.wire);
  final String wire;

  static CommandIntentType parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'intent_type');
}

enum CommandConfidence {
  high('high'),
  medium('medium'),
  low('low');

  const CommandConfidence(this.wire);
  final String wire;

  static CommandConfidence parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'confidence');
}

enum CommandSentiment {
  like('like'),
  dislike('dislike');

  const CommandSentiment(this.wire);
  final String wire;

  static CommandSentiment parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'preference_sentiment');
}

enum CommandInventoryOperation {
  set('set'),
  add('add'),
  remove('remove');

  const CommandInventoryOperation(this.wire);
  final String wire;

  static CommandInventoryOperation parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'inventory_operation');
}

enum CommandPreparationStatus {
  ready('ready'),
  confirmationRequired('confirmation_required'),
  needsResolution('needs_resolution'),
  previewRequired('preview_required'),
  unsupported('unsupported');

  const CommandPreparationStatus(this.wire);
  final String wire;

  static CommandPreparationStatus parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'preparation status');
}

enum CommandNextAction {
  execute('execute'),
  confirmThenExecute('confirm_then_execute'),
  nutritionPreview('nutrition_preview'),
  refreshMeal('refresh_meal'),
  openMealEdit('open_meal_edit'),
  openInventoryRepair('open_inventory_repair'),
  none('none');

  const CommandNextAction(this.wire);
  final String wire;

  static CommandNextAction parse(Object? raw) =>
      _enum(values, (v) => v.wire, raw, 'next_action');
}

Map<String, dynamic> _map(Object? raw, String what) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  throw FormatException('$what must be an object');
}

String? _optString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is String) return v;
  throw FormatException('Invalid "$key"');
}

double? _optNumber(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v == null) return null;
  if (v is num) return v.toDouble();
  throw FormatException('Invalid "$key"');
}

bool _requiredBool(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is bool) return v;
  throw FormatException('Missing or invalid "$key"');
}

/// Trusted UI context sent with a command. Ids come from screen state, never
/// from the AI. `focused_shopping_need_id` is always null in this release:
/// the Northstar shopping UI has no single-need focus.
class CommandContext {
  const CommandContext({
    this.surface,
    this.focusedMealPlanItemId,
    this.focusedShoppingNeedId,
  });

  final CommandSurface? surface;
  final String? focusedMealPlanItemId;
  final String? focusedShoppingNeedId;

  Map<String, dynamic> toJson() => {
    if (surface != null) 'surface': surface!.wire,
    if (focusedMealPlanItemId != null)
      'focused_meal_plan_item_id': focusedMealPlanItemId,
    if (focusedShoppingNeedId != null)
      'focused_shopping_need_id': focusedShoppingNeedId,
  };
}

/// The interpreted intent. `amount` / `unit` stay `null` when unstated.
class CommandIntent {
  const CommandIntent({
    required this.intentType,
    required this.confidence,
    this.itemName,
    this.amount,
    this.unit,
    this.preferenceSubject,
    this.preferenceSentiment,
    this.sourceIngredientName,
    this.replacementIngredientName,
    this.requestedMealText,
    this.inventoryOperation,
    this.mealSlot,
    this.dayOffset,
  });

  /// log_snack: breakfast | lunch | dinner | snack, and 0 = today / -1 = yesterday.
  final String? mealSlot;
  final int? dayOffset;

  final CommandIntentType intentType;
  final CommandConfidence confidence;
  final String? itemName;
  final double? amount;
  final String? unit;
  final String? preferenceSubject;
  final CommandSentiment? preferenceSentiment;
  final String? sourceIngredientName;
  final String? replacementIngredientName;
  final String? requestedMealText;
  final CommandInventoryOperation? inventoryOperation;

  factory CommandIntent.fromJson(Object? raw) {
    final j = _map(raw, 'intent');
    return CommandIntent(
      intentType: CommandIntentType.parse(j['intent_type']),
      confidence: CommandConfidence.parse(j['confidence']),
      itemName: _optString(j, 'item_name'),
      amount: _optNumber(j, 'amount'),
      unit: _optString(j, 'unit'),
      preferenceSubject: _optString(j, 'preference_subject'),
      preferenceSentiment:
          j['preference_sentiment'] == null
              ? null
              : CommandSentiment.parse(j['preference_sentiment']),
      sourceIngredientName: _optString(j, 'source_ingredient_name'),
      replacementIngredientName: _optString(j, 'replacement_ingredient_name'),
      requestedMealText: _optString(j, 'requested_meal_text'),
      inventoryOperation:
          j['inventory_operation'] == null
              ? null
              : CommandInventoryOperation.parse(j['inventory_operation']),
      mealSlot: _optString(j, 'meal_slot'),
      dayOffset: j['day_offset'] is int ? j['day_offset'] as int : null,
    );
  }

  /// The semantic intent exactly as the backend interpreted it — no
  /// identifiers, no transcript. Null fields are omitted.
  Map<String, dynamic> toJson() => {
    'intent_type': intentType.wire,
    'confidence': confidence.wire,
    if (itemName != null) 'item_name': itemName,
    if (amount != null) 'amount': amount,
    if (unit != null) 'unit': unit,
    if (preferenceSubject != null) 'preference_subject': preferenceSubject,
    if (preferenceSentiment != null)
      'preference_sentiment': preferenceSentiment!.wire,
    if (sourceIngredientName != null)
      'source_ingredient_name': sourceIngredientName,
    if (replacementIngredientName != null)
      'replacement_ingredient_name': replacementIngredientName,
    if (requestedMealText != null) 'requested_meal_text': requestedMealText,
    if (inventoryOperation != null)
      'inventory_operation': inventoryOperation!.wire,
    if (mealSlot != null) 'meal_slot': mealSlot,
    if (dayOffset != null) 'day_offset': dayOffset,
  };
}

class CommandTarget {
  const CommandTarget({
    this.productKey,
    this.displayName,
    this.amount,
    this.unit,
    this.mealPlanItemId,
    this.shoppingNeedId,
    this.recipeId,
  });

  final String? productKey;
  final String? displayName;
  final double? amount;
  final String? unit;
  final String? mealPlanItemId;
  final String? shoppingNeedId;
  final String? recipeId;

  factory CommandTarget.fromJson(Object? raw) {
    if (raw == null) return const CommandTarget();
    final j = _map(raw, 'target');
    return CommandTarget(
      productKey: _optString(j, 'product_key'),
      displayName: _optString(j, 'display_name'),
      amount: _optNumber(j, 'amount'),
      unit: _optString(j, 'unit'),
      mealPlanItemId: _optString(j, 'meal_plan_item_id'),
      shoppingNeedId: _optString(j, 'shopping_need_id'),
      recipeId: _optString(j, 'recipe_id'),
    );
  }
}

class CommandPreparation {
  const CommandPreparation({
    required this.status,
    required this.nextAction,
    this.resolutionReason,
    this.target = const CommandTarget(),
  });

  final CommandPreparationStatus status;
  final CommandNextAction nextAction;
  final String? resolutionReason;
  final CommandTarget target;

  /// Only these two statuses can ever lead to a domain write.
  bool get isExecutable =>
      status == CommandPreparationStatus.ready ||
      status == CommandPreparationStatus.confirmationRequired;

  bool get needsConfirmation =>
      status == CommandPreparationStatus.confirmationRequired;

  factory CommandPreparation.fromJson(Object? raw) {
    final j = _map(raw, 'preparation');
    return CommandPreparation(
      status: CommandPreparationStatus.parse(j['status']),
      nextAction: CommandNextAction.parse(j['next_action']),
      resolutionReason: _optString(j, 'resolution_reason'),
      target: CommandTarget.fromJson(j['target']),
    );
  }
}

class CommandIntentExtractionResult {
  const CommandIntentExtractionResult({
    required this.available,
    required this.intent,
    required this.preparation,
    required this.degraded,
    required this.errorCode,
    this.provider,
  });

  /// `status == "ok"`. When false there is no local fallback: no intent and
  /// no preparation exist.
  final bool available;
  final CommandIntent? intent;
  final CommandPreparation? preparation;
  final bool degraded;
  final String? errorCode;

  /// Which resolver produced the intent: `deterministic` (the backend's fast
  /// path, no AI call), `openai`, or `unavailable`. Observability only.
  final String? provider;

  factory CommandIntentExtractionResult.fromJson(Object? raw) {
    final j = _map(raw, 'extraction result');
    final status = j['status'];
    if (status != 'ok' && status != 'unavailable') {
      throw FormatException('Unknown extraction status: $status');
    }
    final available = status == 'ok';
    final intent = j['intent'];
    final preparation = j['preparation'];
    if (available && (intent == null || preparation == null)) {
      throw const FormatException('Extraction "ok" without intent/preparation');
    }
    return CommandIntentExtractionResult(
      available: available,
      intent: intent == null ? null : CommandIntent.fromJson(intent),
      preparation:
          preparation == null ? null : CommandPreparation.fromJson(preparation),
      degraded: _requiredBool(j, 'degraded'),
      errorCode: _optString(j, 'error_code'),
      provider: _optString(j, 'provider'),
    );
  }
}

class CommandExecuteRequest {
  const CommandExecuteRequest({
    required this.intent,
    required this.context,
    required this.idempotencyKey,
    required this.source,
    required this.confirmed,
  });

  final CommandIntent intent;
  final CommandContext context;
  final String idempotencyKey;
  final CommandSource source;
  final bool confirmed;

  /// No transcript, no audio, no raw AI JSON.
  Map<String, dynamic> toJson() => {
    'intent': intent.toJson(),
    'context': context.toJson(),
    'idempotency_key': idempotencyKey,
    'source': source.wire,
    'confirmed': confirmed,
  };
}

class CommandExecutionResult {
  const CommandExecutionResult({
    required this.executed,
    required this.replayed,
    required this.preparation,
    this.mealStatus,
    this.deductionCount,
    this.shoppingNeedId,
    this.mealPlanItemId,
  });

  final bool executed;
  final bool replayed;
  final CommandPreparation preparation;
  final String? mealStatus;
  final int? deductionCount;

  /// The exact Need an `add_shopping_item` created - what its Undo cancels.
  final String? shoppingNeedId;
  final String? mealPlanItemId;

  factory CommandExecutionResult.fromJson(Object? raw) {
    final j = _map(raw, 'execution result');
    final deductions = j['deduction_count'];
    if (deductions != null && deductions is! int) {
      throw const FormatException('Invalid "deduction_count"');
    }
    return CommandExecutionResult(
      executed: _requiredBool(j, 'executed'),
      replayed: j['replayed'] == null ? false : _requiredBool(j, 'replayed'),
      preparation: CommandPreparation.fromJson(j['preparation']),
      mealStatus: _optString(j, 'meal_status'),
      deductionCount: deductions as int?,
      shoppingNeedId: _optString(j, 'shopping_need_id'),
      mealPlanItemId: _optString(j, 'meal_plan_item_id'),
    );
  }
}

/// One interpreted action of a multi-action utterance, with the backend's
/// deterministic preparation. Read-only: nothing has been saved yet.
class CommandBatchAction {
  const CommandBatchAction({required this.intent, required this.preparation});

  final CommandIntent intent;
  final CommandPreparation preparation;

  factory CommandBatchAction.fromJson(Object? raw) {
    final j = _map(raw, 'batch action');
    return CommandBatchAction(
      intent: CommandIntent.fromJson(j['intent']),
      preparation: CommandPreparation.fromJson(j['preparation']),
    );
  }
}

/// `POST /ai/{ws}/command-batch/extract`: an ORDERED list, self-corrections
/// already resolved by the backend.
class CommandBatchExtractionResult {
  const CommandBatchExtractionResult({
    required this.available,
    required this.actions,
    required this.degraded,
    required this.errorCode,
    this.provider,
  });

  final bool available;
  final List<CommandBatchAction> actions;
  final bool degraded;
  final String? errorCode;
  final String? provider;

  factory CommandBatchExtractionResult.fromJson(Object? raw) {
    final j = _map(raw, 'batch extraction result');
    final status = j['status'];
    if (status != 'ok' && status != 'unavailable') {
      throw FormatException('Unknown extraction status: $status');
    }
    final list = j['actions'];
    if (list is! List) throw const FormatException('Invalid "actions"');
    return CommandBatchExtractionResult(
      available: status == 'ok',
      actions: [for (final a in list) CommandBatchAction.fromJson(a)],
      degraded: _requiredBool(j, 'degraded'),
      errorCode: _optString(j, 'error_code'),
      provider: _optString(j, 'provider'),
    );
  }
}

/// The ACTUAL outcome of one action of an executed batch.
class CommandBatchActionOutcome {
  const CommandBatchActionOutcome({
    required this.index,
    required this.outcome,
    this.preparationStatus,
  });

  final int index;

  /// The backend's preparation status for a `not_executed` action
  /// (e.g. `preview_required` = a food waiting for the estimate confirmation).
  final String? preparationStatus;

  /// applied | replayed | not_executed | forbidden | not_found | conflict | rejected
  final String outcome;

  bool get saved => outcome == 'applied' || outcome == 'replayed';

  factory CommandBatchActionOutcome.fromJson(Object? raw) {
    final j = _map(raw, 'batch outcome');
    final index = j['index'];
    final outcome = j['outcome'];
    if (index is! int || outcome is! String) {
      throw const FormatException('Invalid batch outcome');
    }
    final execute = j['execute'];
    final prep = execute is Map ? execute['preparation'] : null;
    return CommandBatchActionOutcome(
      index: index,
      outcome: outcome,
      preparationStatus: prep is Map && prep['status'] is String
          ? prep['status'] as String
          : null,
    );
  }
}

class CommandBatchExecutionResult {
  const CommandBatchExecutionResult({
    required this.results,
    required this.allDone,
  });

  final List<CommandBatchActionOutcome> results;
  final bool allDone;

  factory CommandBatchExecutionResult.fromJson(Object? raw) {
    final j = _map(raw, 'batch execution result');
    final list = j['results'];
    if (list is! List) throw const FormatException('Invalid "results"');
    return CommandBatchExecutionResult(
      results: [for (final r in list) CommandBatchActionOutcome.fromJson(r)],
      allDone: _requiredBool(j, 'all_done'),
    );
  }
}

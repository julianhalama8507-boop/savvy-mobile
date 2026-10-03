import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/cross_world_refresh.dart';
import '../../../app/navigation.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../../shopping/state/northstar_shopping_controller.dart';
import '../../today/state/today_controller.dart';
import '../data/command_repository.dart';
import '../models/command_models.dart';

/// Trusted UI context for a command, derived from screen state only.
///
/// The focused meal is the backend's own planned-focus meal id, sent only
/// while the Dashboard is the active world. No shopping need is ever focused
/// in this release, so `focused_shopping_need_id` stays null.
final commandContextProvider = Provider.autoDispose<CommandContext>((ref) {
  final tab = ref.watch(selectedTabProvider);
  final surface = switch (tab) {
    SavvyTab.dashboard => CommandSurface.dashboard,
    SavvyTab.shopping => CommandSurface.shopping,
    SavvyTab.finance => CommandSurface.finance,
  };
  String? mealId;
  if (tab == SavvyTab.dashboard) {
    final id =
        ref.watch(todayControllerProvider).valueOrNull?.plannedFocus?.mealId;
    if (id != null && id.isNotEmpty) mealId = id;
  }
  return CommandContext(surface: surface, focusedMealPlanItemId: mealId);
});

enum CommandPhase {
  idle,
  extracting,
  prepared,
  executing,
  executed,
  unavailable,
  failed,
}

/// Transient state of one command. The transcript lives in memory only and
/// is dropped by [CommandController.reset] / provider disposal.
class CommandState {
  const CommandState({
    this.phase = CommandPhase.idle,
    this.transcript,
    this.source = CommandSource.text,
    this.intent,
    this.preparation,
    this.result,
    this.errorMessage,
  });

  final CommandPhase phase;
  final String? transcript;
  final CommandSource source;
  final CommandIntent? intent;
  final CommandPreparation? preparation;
  final CommandExecutionResult? result;
  final String? errorMessage;

  bool get busy =>
      phase == CommandPhase.extracting || phase == CommandPhase.executing;
}

final commandControllerProvider =
    NotifierProvider.autoDispose<CommandController, CommandState>(
      CommandController.new,
    );

class CommandController extends AutoDisposeNotifier<CommandState> {
  bool _disposed = false;
  int _generation = 0;

  /// Created when an executable preparation arrives; reused on retry of the
  /// same command; replaced when a new transcript is submitted.
  String? _idempotencyKey;
  CommandContext? _context;

  /// Exposed for tests only.
  String? get debugIdempotencyKey => _idempotencyKey;

  @override
  CommandState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _idempotencyKey = null;
      _context = null;
    });
    return const CommandState();
  }

  void reset() {
    _generation++;
    _idempotencyKey = null;
    _context = null;
    state = const CommandState();
  }

  Future<void> submit(
    String transcript, {
    CommandSource source = CommandSource.text,
  }) async {
    final text = transcript.trim();
    if (text.isEmpty || state.busy) return;
    final generation = ++_generation;
    _idempotencyKey = null;
    final context = ref.read(commandContextProvider);
    _context = context;
    state = CommandState(
      phase: CommandPhase.extracting,
      transcript: text,
      source: source,
    );
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    try {
      final result = await ref
          .read(commandRepositoryProvider)
          .extractIntent(workspaceId, transcript: text, context: context);
      if (_disposed || generation != _generation) return;
      if (!result.available) {
        state = CommandState(
          phase: CommandPhase.unavailable,
          transcript: text,
          source: source,
        );
        return;
      }
      final preparation = result.preparation!;
      if (preparation.isExecutable) {
        _idempotencyKey = generateIdempotencyKey();
      }
      state = CommandState(
        phase: CommandPhase.prepared,
        transcript: text,
        source: source,
        intent: result.intent,
        preparation: preparation,
      );
    } catch (error) {
      if (_disposed || generation != _generation) return;
      state = CommandState(
        phase: CommandPhase.failed,
        transcript: text,
        source: source,
        errorMessage: _message(error),
      );
    }
  }

  /// Executes the prepared command after a deliberate user tap.
  ///
  /// `ready` runs with `confirmed=false`. `confirmation_required` runs with
  /// `confirmed=true` ONLY when [userConfirmed] is set by an explicit
  /// confirmation. Every other status never reaches the backend.
  Future<void> execute({bool userConfirmed = false}) async {
    final preparation = state.preparation;
    final intent = state.intent;
    final key = _idempotencyKey;
    final context = _context;
    if (preparation == null ||
        intent == null ||
        key == null ||
        context == null ||
        !preparation.isExecutable ||
        state.busy ||
        state.phase == CommandPhase.executed) {
      return;
    }
    if (preparation.needsConfirmation && !userConfirmed) return;

    final generation = _generation;
    final previous = state;
    state = CommandState(
      phase: CommandPhase.executing,
      transcript: previous.transcript,
      source: previous.source,
      intent: intent,
      preparation: preparation,
    );
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    try {
      final result = await ref
          .read(commandRepositoryProvider)
          .execute(
            workspaceId,
            CommandExecuteRequest(
              intent: intent,
              context: context,
              idempotencyKey: key,
              source: previous.source,
              confirmed: preparation.needsConfirmation,
            ),
          );
      if (_disposed || generation != _generation) return;
      state = CommandState(
        phase: CommandPhase.executed,
        transcript: previous.transcript,
        source: previous.source,
        intent: intent,
        preparation: result.preparation,
        result: result,
      );
      if (result.executed) await _refreshAfter(intent.intentType);
    } catch (error) {
      if (_disposed || generation != _generation) return;
      // Prepared state and key are kept: a retry is a replay, not a repeat.
      state = CommandState(
        phase: CommandPhase.prepared,
        transcript: previous.transcript,
        source: previous.source,
        intent: intent,
        preparation: preparation,
        errorMessage: _message(error),
      );
    }
  }

  Future<void> _refreshAfter(CommandIntentType type) async {
    try {
      await refreshAfterCommand(ref, type);
      if (_disposed) return;
      if ((type == CommandIntentType.addShoppingItem ||
              type == CommandIntentType.removeShoppingItem) &&
          ref.exists(northstarShoppingControllerProvider)) {
        await ref.read(northstarShoppingControllerProvider.notifier).refresh();
      }
    } catch (_) {
      // Secondary refresh only: the executed command must not be reported as
      // failed; the refreshed controllers surface their own error state.
    }
  }

  static String _message(Object error) =>
      error is ApiException ? error.message : 'Befehl fehlgeschlagen.';
}

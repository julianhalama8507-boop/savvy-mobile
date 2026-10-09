import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/state/session_controller.dart';

/// ONE reversible action: what was done, and how to take it back.
///
/// [revert] must undo the REAL persisted mutation (through the domain's own
/// reversal path) - never just local UI state.
@immutable
class UndoAction {
  const UndoAction({
    required this.id,
    required this.label,
    required this.revert,
  });

  /// Monotonic, so an in-flight revert can tell that a newer action replaced it.
  final int id;
  final String label;
  final Future<void> Function() revert;
}

@immutable
class UndoState {
  const UndoState({this.current, this.reverting = false, this.error});

  /// The single current Undo opportunity, or `null` (X hidden).
  final UndoAction? current;
  final bool reverting;

  /// A human-readable failure of the LAST revert attempt, shown once.
  final String? error;

  bool get visible => current != null;
}

/// The one global "last reversible action" concept.
///
/// Rules (each is a test):
///  * an action is registered only AFTER its mutation succeeded;
///  * exactly one is current: registering a new one cancels the old timer,
///    drops the old handle and starts a fresh window;
///  * the window is at most [window] (10 s); after it the handle is destroyed;
///  * a successful [undo] hides the X immediately;
///  * a different user or workspace (logout / workspace switch) clears it
///    immediately.
class UndoController extends Notifier<UndoState> {
  /// Maximum time an Undo stays available after its mutation succeeded.
  static const Duration window = Duration(seconds: 10);

  Timer? _timer;
  int _sequence = 0;

  @override
  UndoState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });
    // Logout and workspace switches both change this identity: whatever was
    // reversible in the previous session/workspace is gone with it.
    ref.listen<(int?, String?)>(
      sessionControllerProvider.select((async) {
        final s = async.valueOrNull;
        return (s?.userId, s?.workspaceId);
      }),
      (previous, next) {
        if (previous != next) clear();
      },
    );
    return const UndoState();
  }

  /// Makes [revert] the single current Undo opportunity for [window].
  void register({
    required String label,
    required Future<void> Function() revert,
  }) {
    _timer?.cancel();
    final id = ++_sequence;
    state = UndoState(
      current: UndoAction(id: id, label: label, revert: revert),
    );
    _timer = Timer(window, () => _expire(id));
  }

  void _expire(int id) {
    if (state.current?.id != id || state.reverting) return;
    _timer = null;
    state = const UndoState();
  }

  /// Hides the X and destroys the handle (logout, workspace switch, ...).
  void clear() {
    _timer?.cancel();
    _timer = null;
    _sequence++; // any in-flight revert is now stale
    state = const UndoState();
  }

  /// The user tapped the X. Returns `true` when the mutation was reversed.
  Future<bool> undo() async {
    final action = state.current;
    if (action == null || state.reverting) return false;
    _timer?.cancel();
    _timer = null;
    state = UndoState(current: action, reverting: true);
    try {
      await action.revert();
    } catch (_) {
      if (state.current?.id == action.id) {
        // The handle is spent: a failed reversal is reported, not retried
        // blindly (a retry is a new, deliberate action by the user).
        state = const UndoState(error: 'Rückgängig machen hat nicht geklappt.');
      }
      return false;
    }
    if (state.current?.id == action.id) state = const UndoState();
    return true;
  }

  /// Acknowledges (hides) a shown revert error.
  void dismissError() {
    if (state.error != null) state = const UndoState();
  }
}

final undoControllerProvider = NotifierProvider<UndoController, UndoState>(
  UndoController.new,
);

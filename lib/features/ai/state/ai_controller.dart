import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../data/ai_repository.dart';
import '../models/ai_models.dart';

/// Where an AI request currently stands.
enum AiPhase { idle, loading, success, failure }

/// Immutable view state of a single AI conversation turn.
///
/// One turn, not a transcript: SPEC-007 explicitly excludes conversation
/// memory. Keeping the state single-turn means a later memory SPEC adds a
/// list here instead of unpicking an accidental one.
class AiState {
  const AiState({
    this.phase = AiPhase.idle,
    this.reply,
    this.error,
    this.lastMessage,
  });

  final AiPhase phase;
  final AiChatReply? reply;
  final AiError? error;

  /// The prompt behind the current [phase] — needed so [AiController.retry]
  /// can resend without the widget having to hold it.
  final String? lastMessage;

  bool get isLoading => phase == AiPhase.loading;
  bool get hasReply => reply != null;

  /// Whether a retry button should be offered at all.
  ///
  /// False for `busy`/`duplicate`: retrying there would only collide with
  /// the request that is already running.
  bool get canRetry =>
      phase == AiPhase.failure &&
      error != null &&
      error!.isRetryable &&
      lastMessage != null;

  AiState copyWith({
    AiPhase? phase,
    AiChatReply? reply,
    AiError? error,
    String? lastMessage,
    bool clearReply = false,
    bool clearError = false,
  }) {
    return AiState(
      phase: phase ?? this.phase,
      reply: clearReply ? null : (reply ?? this.reply),
      error: clearError ? null : (error ?? this.error),
      lastMessage: lastMessage ?? this.lastMessage,
    );
  }
}

/// Owns the lifecycle of AI requests for one screen (SPEC-007).
///
/// ## Budget protection, client side
///
/// The server enforces the real limits (`savvy/ai/limits.py`) — a modified
/// client cannot bypass those. These guards exist so that a request which
/// would be rejected anyway is never sent in the first place:
///
///  * **Single-flight** — [send] returns immediately while a request is in
///    flight. One AI request per screen, exactly as SPEC-007 requires.
///  * **Double-submit guard** — a second tap within [_minInterval] is
///    dropped. Mirrors the server's `AI_MIN_INTERVAL_SECONDS`.
///  * **Cancellation** — every request carries a [CancelToken], cancelled
///    on [cancel] and on dispose. An abandoned screen never leaves a paid
///    request running for an answer nobody will read.
///  * **No automatic anything** — [build] performs no request, nothing
///    starts a chat on its own, nothing re-fires on rebuild, and a failure
///    never retries itself. Retrying is always a deliberate user action via
///    [retry].
///
/// ## Why there is no `Timer` in here
///
/// A timer-based debounce still fires eventually — a scheduled request the
/// user may no longer want, and one more thing to leak on dispose. Dropping
/// the extra tap outright is both cheaper and simpler to reason about.
class AiController extends AutoDisposeNotifier<AiState> {
  /// Matches the server default (`AI_MIN_INTERVAL_SECONDS=1.0`). Taps closer
  /// together than this would be rejected with 429 anyway.
  static const Duration _minInterval = Duration(milliseconds: 1000);

  CancelToken? _cancelToken;
  DateTime? _lastSubmittedAt;

  @override
  AiState build() {
    // No request here. `build()` runs on every provider (re)creation, so a
    // network call in this method is the single most expensive mistake
    // available in Riverpod — with an LLM behind it, it bills for every
    // rebuild. It stays pure.
    ref.onDispose(() {
      // The screen is gone; nobody will read the answer. Stop paying for it.
      _cancelToken?.cancel('Screen wurde geschlossen.');
      _cancelToken = null;
    });
    return const AiState();
  }

  /// Sends [message] to the gateway.
  ///
  /// Returns the reply on success and `null` when the request was dropped by
  /// a guard, cancelled, or failed — inspect [state] for the reason. Never
  /// throws: an AI question failing must not be able to crash a screen.
  Future<AiChatReply?> send(String message) async {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return null;

    // Guard 1: single-flight.
    if (state.isLoading) return null;

    // Guard 2: double submit.
    final now = DateTime.now();
    final last = _lastSubmittedAt;
    if (last != null && now.difference(last) < _minInterval) return null;
    _lastSubmittedAt = now;

    return _run(trimmed);
  }

  /// Resends the last prompt after a failure.
  ///
  /// Only ever called from an explicit user tap, and only when
  /// [AiState.canRetry] is true. There is no automatic retry anywhere in
  /// this class: the backend already retries the one failure mode that is
  /// provably safe to repeat, and a client-side loop on top of that is how
  /// an API budget disappears overnight.
  Future<AiChatReply?> retry() async {
    if (!state.canRetry) return null;
    final message = state.lastMessage;
    if (message == null) return null;
    if (state.isLoading) return null;
    _lastSubmittedAt = DateTime.now();
    return _run(message);
  }

  /// Aborts the in-flight request and returns to idle.
  void cancel() {
    _cancelToken?.cancel('Vom Nutzer abgebrochen.');
    _cancelToken = null;
    if (state.isLoading) {
      state = state.copyWith(phase: AiPhase.idle, clearError: true);
    }
  }

  /// Clears the visible reply and error without touching the guards.
  void reset() {
    state = const AiState();
  }

  Future<AiChatReply?> _run(String message) async {
    final token = CancelToken();
    _cancelToken = token;

    state = state.copyWith(
      phase: AiPhase.loading,
      lastMessage: message,
      clearError: true,
    );

    try {
      final reply = await ref.read(aiRepositoryProvider).chat(
            ref.read(activeWorkspaceIdProvider),
            message,
            cancelToken: token,
          );
      // The screen may have gone away while we were waiting. Writing to a
      // disposed notifier throws, and the answer has nowhere to go anyway.
      if (token.isCancelled) return null;
      state = state.copyWith(phase: AiPhase.success, reply: reply);
      return reply;
    } on AiError catch (e) {
      if (e.kind == AiErrorKind.cancelled || token.isCancelled) {
        // A cancellation is something the user asked for, not a failure.
        // Showing a red card here would be blaming them for their own tap.
        return null;
      }
      state = state.copyWith(phase: AiPhase.failure, error: e);
      return null;
    } catch (e) {
      if (token.isCancelled) return null;
      state = state.copyWith(
        phase: AiPhase.failure,
        error: AiError(
          kind: AiErrorKind.unknown,
          message: 'AI-Anfrage fehlgeschlagen: $e',
        ),
      );
      return null;
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }
}

/// Per-screen AI controller.
///
/// `autoDispose` on purpose: leaving a screen must tear the controller down
/// so its `onDispose` cancels any in-flight request. A keep-alive provider
/// would quietly keep paying for answers nobody is waiting for.
final aiControllerProvider =
    AutoDisposeNotifierProvider<AiController, AiState>(AiController.new);

/// Gateway availability, fetched once and cached.
///
/// A `FutureProvider` rather than something the controller loads, so reading
/// it can never be confused with sending a prompt: this endpoint is free,
/// `POST /chat` is not.
final aiStatusProvider = FutureProvider<AiStatus>((ref) async {
  return ref.watch(aiRepositoryProvider).fetchStatus(ref.watch(activeWorkspaceIdProvider));
});

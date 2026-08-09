import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../data/auth_repository.dart';
import '../data/token_storage.dart';
import '../models/auth_models.dart';

export '../models/auth_models.dart' show SessionData;

/// The single source of truth for "who is logged in, on which workspace".
///
/// `null` state means unauthenticated. Non-null means fully resolved: a
/// live access token AND a workspace id that has been confirmed (via a real
/// `GET /workspaces/{id}` call) to belong to that user. [AppGate] gates the
/// entire app on this before anything workspace-scoped is ever built, so
/// no other controller has to handle "not logged in yet" itself.
///
/// Not `autoDispose`: exactly one session exists for the lifetime of the
/// app process, and every workspace-scoped provider needs it kept alive.
class SessionController extends AsyncNotifier<SessionData?> {
  /// App start: tries to resume a session from the stored refresh token.
  /// No stored token, or a refresh/workspace-confirmation failure, both
  /// resolve to `null` (unauthenticated) rather than throwing — a stale or
  /// revoked token is an expected, ordinary case (not an [AsyncError]),
  /// and must land the user cleanly on the login screen, not an error
  /// screen with a retry button that will only fail again.
  @override
  Future<SessionData?> build() async {
    final storage = ref.watch(tokenStorageProvider);
    final storedRefreshToken = await storage.readRefreshToken();
    if (storedRefreshToken == null) return null;

    try {
      final authRepo = ref.read(authRepositoryProvider);
      final tokens = await authRepo.refresh(storedRefreshToken);
      return _resolveSession(tokens);
    } catch (_) {
      // Refresh token expired/revoked, or the workspace it resolves to
      // could no longer be confirmed. Either way this is not a live
      // session — clear it so a future launch doesn't keep retrying a
      // dead token, and drop the user cleanly at login.
      await storage.clear();
      return null;
    }
  }

  Future<void> login({required String email, required String password}) async {
    state = const AsyncLoading<SessionData?>().copyWithPrevious(state);
    state = await AsyncValue.guard(() async {
      final tokens =
          await ref.read(authRepositoryProvider).login(email: email, password: password);
      return _resolveSession(tokens);
    });
  }

  Future<void> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    state = const AsyncLoading<SessionData?>().copyWithPrevious(state);
    state = await AsyncValue.guard(() async {
      final tokens = await ref.read(authRepositoryProvider).register(
            email: email,
            password: password,
            displayName: displayName,
          );
      return _resolveSession(tokens);
    });
  }

  Future<void> logout() async {
    final current = state.valueOrNull;
    if (current != null) {
      // Best-effort — the backend already treats an unknown/revoked token
      // as success, and a network failure here must not trap the user in
      // a "logged in" state they explicitly asked to leave.
      try {
        await ref.read(authRepositoryProvider).logout(current.refreshToken);
      } catch (_) {
        // Deliberately swallowed — see above.
      }
    }
    await ref.read(tokenStorageProvider).clear();
    state = const AsyncData<SessionData?>(null);
  }

  /// Wired to [ApiClient.onUnauthorized]. A 401 from any authenticated call
  /// means the access token this session was carrying is no longer
  /// accepted server-side (expired past what the client tracked, or the
  /// backend force-revoked it). One silent refresh attempt; if that also
  /// fails, sign out cleanly so [AppGate] returns the user to login rather
  /// than leaving every subsequent call failing quietly.
  ///
  /// Deliberately does not retry the request that triggered the 401 — see
  /// the "Remaining limitations" note in the audit report: the caller sees
  /// that one call fail and, on retry (e.g. AsyncView's retry CTA), gets
  /// the now-refreshed token.
  Future<void> handleUnauthorized() async {
    final current = state.valueOrNull;
    if (current == null) return; // Already signed out; nothing to do.
    try {
      final tokens = await ref.read(authRepositoryProvider).refresh(current.refreshToken);
      state = AsyncData(await _resolveSession(tokens));
    } catch (_) {
      await ref.read(tokenStorageProvider).clear();
      state = const AsyncData<SessionData?>(null);
    }
  }

  /// Turns a fresh [AuthTokens] into a confirmed [SessionData]: derives the
  /// deterministic default-workspace id from the authenticated user id
  /// (matching the backend's own provisioning convention —
  /// `_provision_default_workspace` in `savvy/auth/router.py`, which always
  /// creates exactly `user-{id}-workspace` at registration) and then
  /// confirms it with a real, bearer-authed call rather than trusting the
  /// guess. Persists the refresh token on success.
  Future<SessionData> _resolveSession(AuthTokens tokens) async {
    final authRepo = ref.read(authRepositoryProvider);
    final user = await authRepo.me(tokens.accessToken);
    final workspaceId = 'user-${tokens.userId}-workspace';

    try {
      await authRepo.confirmWorkspace(workspaceId, tokens.accessToken);
    } on ApiException catch (e) {
      // The deterministic id didn't resolve to a workspace this user can
      // access. This should not happen for a user who registered through
      // this same backend (registration always provisions it), but if it
      // does, this is exactly the "no authoritative source exists" case —
      // fail loudly rather than inventing a fallback workspace id.
      throw StateError(
        'Could not confirm workspace "$workspaceId" for user ${tokens.userId}: '
        '${e.message}. The backend has no other way for this client to '
        'discover the user\'s workspace id (no "list my workspaces" '
        'endpoint exists) — this is a backend gap, not a client bug.',
      );
    }

    await ref.read(tokenStorageProvider).save(
          refreshToken: tokens.refreshToken,
          userId: tokens.userId,
        );

    return SessionData(
      userId: tokens.userId,
      email: user.email,
      displayName: user.displayName,
      workspaceId: workspaceId,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
    );
  }
}

final sessionControllerProvider =
    AsyncNotifierProvider<SessionController, SessionData?>(SessionController.new);

/// Convenience view for every workspace-scoped repository call.
///
/// Throws if read before an authenticated session exists — that is a
/// programming error, not a runtime state to handle gracefully: [AppGate]
/// must only mount workspace-scoped screens once
/// `sessionControllerProvider` is `AsyncData` with a non-null value, so no
/// widget below it should ever be able to read this while unauthenticated.
final activeWorkspaceIdProvider = Provider<String>((ref) {
  final session = ref.watch(sessionControllerProvider).valueOrNull;
  if (session == null) {
    throw StateError(
      'activeWorkspaceIdProvider read with no authenticated session. '
      'This provider must only be read from inside the authenticated '
      'subtree that AppGate mounts after sessionControllerProvider '
      'resolves to a non-null SessionData.',
    );
  }
  return session.workspaceId;
});

/// Convenience view of the acting user's numeric id, for ownership-display
/// logic (e.g. "is this fridge item mine?") that used to read
/// `AppConfig.currentUserId`. Same fail-loudly contract as
/// [activeWorkspaceIdProvider].
final activeUserIdProvider = Provider<int>((ref) {
  final session = ref.watch(sessionControllerProvider).valueOrNull;
  if (session == null) {
    throw StateError(
      'activeUserIdProvider read with no authenticated session.',
    );
  }
  return session.userId;
});

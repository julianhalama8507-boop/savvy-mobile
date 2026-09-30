import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../data/auth_repository.dart';
import '../data/token_storage.dart';
import '../data/workspace_repository.dart';
import '../models/auth_models.dart';

export '../models/auth_models.dart' show SessionData, WorkspaceSummary;

/// The single source of truth for "who is logged in, on which workspace".
///
/// `null` state means unauthenticated. Non-null means fully resolved: a
/// live access token, the authoritative list of workspaces this user can
/// access (`GET /workspaces/mine` — SPEC-014A), and a currently-selected
/// workspace id drawn from that list. [AppGate] gates the entire app on
/// this before anything workspace-scoped is ever built, so no other
/// controller has to handle "not logged in yet" itself.
///
/// Not `autoDispose`: exactly one session exists for the lifetime of the
/// app process, and every workspace-scoped provider needs it kept alive.
class SessionController extends AsyncNotifier<SessionData?> {
  /// App start: tries to resume a session from the stored refresh token.
  ///
  /// No stored token resolves to `null` (unauthenticated). A stored token
  /// the server DEFINITIVELY rejects (401/403/400/422 from `/auth/refresh`)
  /// is expected and ordinary: it is cleared and the user lands cleanly on
  /// login. Every OTHER failure — no connectivity, a timeout, a 5xx/cold
  /// backend — is NOT evidence the account is gone: the stored token is
  /// kept and the error surfaces as an [AsyncError] so [AppGate]'s
  /// error/retry card can retry against the still-valid token. (Before this,
  /// any failure at all cleared the token, so a bad connection at launch
  /// looked like "my account disappeared".)
  ///
  /// `/auth/refresh` ROTATES the token — the server revokes the one used and
  /// issues a new pair — so the new refresh token is persisted immediately,
  /// before anything else (`/auth/me`, `/workspaces/mine`) can fail or the
  /// app can be killed; otherwise the only valid token would be lost.
  @override
  Future<SessionData?> build() async {
    final storage = ref.watch(tokenStorageProvider);
    final storedRefreshToken = await storage.readRefreshToken();
    if (storedRefreshToken == null) return null;

    try {
      final tokens = await ref.read(authRepositoryProvider).refresh(storedRefreshToken);
      await storage.save(refreshToken: tokens.refreshToken, userId: tokens.userId);
      return await _resolveSession(tokens);
    } on ApiException catch (error) {
      if (_isDefinitiveRejection(error)) {
        await storage.clear();
        return null;
      }
      rethrow;
    }
  }

  /// The server answered and said this credential is not valid — as opposed
  /// to "could not reach the server" or "the server failed".
  static bool _isDefinitiveRejection(ApiException error) {
    final code = error.statusCode;
    return code == 400 || code == 401 || code == 403 || code == 422;
  }

  Future<void> login({required String email, required String password}) async {
    state = const AsyncLoading<SessionData?>().copyWithPrevious(state);
    // POL-57 Phase 3: `.copyWithPrevious(state)` on the guard's result (not
    // a bare assignment) so a failed attempt keeps `hasValue`/`value`
    // pointing at the prior state (`null` here — login/register only ever
    // run while unauthenticated) instead of becoming a bare `AsyncError`
    // with no previous value. `AsyncData.copyWithPrevious` is a no-op on
    // success, so this is safe unconditionally. See [AsyncView.skipError]'s
    // doc comment for why this matters: without it, AppGate's own session
    // gate would swap the whole screen for the generic error/retry card on
    // every failed login/register attempt, wiping out the form the user
    // was mid-typing on.
    state = (await AsyncValue.guard<SessionData?>(() async {
      try {
        final tokens =
            await ref.read(authRepositoryProvider).login(email: email, password: password);
        return await _resolveSession(tokens);
      } catch (error) {
        // SPEC-028: login is a meaningful, deliberate user action — an
        // infrastructure failure here (never a wrong-password/validation
        // outcome, which `forFlow` itself filters out) is a genuine
        // reliability signal. Rethrown unchanged so AsyncValue.guard still
        // captures it exactly as before.
        _captureRecoverableError(error);
        rethrow;
      }
    }))
        .copyWithPrevious(state);
  }

  Future<void> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    state = const AsyncLoading<SessionData?>().copyWithPrevious(state);
    // POL-57 Phase 3: see the matching comment in [login] — preserves the
    // previous (unauthenticated) value on a failed attempt.
    state = (await AsyncValue.guard<SessionData?>(() async {
      try {
        final tokens = await ref.read(authRepositoryProvider).register(
              email: email,
              password: password,
              displayName: displayName,
            );
        final session = await _resolveSession(tokens);
        // SPEC-028: fired only after the backend account-creation call
        // above has already succeeded — never speculatively.
        analytics.capture(const SignupCompleted());
        return session;
      } catch (error) {
        _captureRecoverableError(error);
        rethrow;
      }
    }))
        .copyWithPrevious(state);
  }

  static void _captureRecoverableError(Object error) {
    final event = RecoverableErrorEvent.forFlow(RecoverableErrorFlow.auth, error);
    if (event != null) analytics.capture(event);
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
    // SPEC-028: clears the analytics identity so a later login (same or
    // different account, same device) never inherits this session's
    // history — see Analytics.reset's doc comment.
    analytics.reset();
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
    final storage = ref.read(tokenStorageProvider);
    try {
      final tokens = await ref.read(authRepositoryProvider).refresh(current.refreshToken);
      await storage.save(refreshToken: tokens.refreshToken, userId: tokens.userId);
      state = AsyncData(
        await _resolveSession(tokens, preferredWorkspaceId: current.workspaceId),
      );
    } on ApiException catch (error) {
      // Only a definitive rejection ends the session. A transient failure
      // keeps the current session (and stored token) so a retry can work.
      if (_isDefinitiveRejection(error)) {
        await storage.clear();
        state = const AsyncData<SessionData?>(null);
      }
    }
  }

  /// Turns a fresh [AuthTokens] into a confirmed [SessionData].
  ///
  /// SPEC-014A: workspace membership is discovered from the real,
  /// authoritative `GET /workspaces/mine` — never guessed. A user can now
  /// belong to more than one workspace (their own personal default plus
  /// any shared household they've been invited into and accepted), so this
  /// also decides *which* of those accessible workspaces becomes the
  /// initially-selected one — see [_selectWorkspaceId].
  ///
  /// [preferredWorkspaceId] carries the previously-selected workspace
  /// across a silent token refresh ([handleUnauthorized]) so an explicit
  /// in-session workspace switch survives that refresh instead of quietly
  /// reverting to the default. It is intentionally *not* threaded through
  /// on a cold app start ([build]) or a fresh [login]/[register] — there is
  /// no prior in-memory selection to preserve in either case, so the
  /// default-selection algorithm applies.
  Future<SessionData> _resolveSession(
    AuthTokens tokens, {
    String? preferredWorkspaceId,
  }) async {
    final authRepo = ref.read(authRepositoryProvider);
    final workspaceRepo = ref.read(workspaceRepositoryProvider);
    final user = await authRepo.me(tokens.accessToken);
    final memberships = await workspaceRepo.listMine(tokens.accessToken);

    if (memberships.isEmpty) {
      // Every account is provisioned a personal workspace at registration
      // (`_provision_default_workspace` in `savvy/auth/router.py`), so a
      // authenticated user with zero accessible workspaces is an
      // inconsistent backend state, not a legitimate empty case — refusing
      // to fabricate a workspace id here rather than papering over it.
      throw StateError(
        'Authenticated user ${tokens.userId} has zero accessible '
        'workspaces. This should be impossible under current provisioning '
        '— refusing to invent a fallback workspace id.',
      );
    }

    final workspaceId = _selectWorkspaceId(
      memberships: memberships,
      preferredWorkspaceId: preferredWorkspaceId,
      userId: tokens.userId,
    );

    await ref.read(tokenStorageProvider).save(
          refreshToken: tokens.refreshToken,
          userId: tokens.userId,
        );

    // SPEC-028: the ONE place every session-resolution path (cold-start
    // restore, login, register, silent refresh) converges — see
    // Analytics.identify's doc comment for why this carries only an opaque,
    // pseudonymous id derived from the internal numeric user id (never
    // email/displayName) plus the closed household-mode vocabulary, never
    // the raw workspace id itself.
    _identify(userId: tokens.userId, workspaceId: workspaceId, workspaces: memberships);

    return SessionData(
      userId: tokens.userId,
      email: user.email,
      displayName: user.displayName,
      workspaceId: workspaceId,
      workspaces: memberships,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
    );
  }

  static void _identify({
    required int userId,
    required String workspaceId,
    required List<WorkspaceSummary> workspaces,
  }) {
    final matches = workspaces.where((w) => w.id == workspaceId);
    final workspaceMode = matches.isEmpty ? null : matches.first.mode;
    analytics.identify('savvy_user_$userId', workspaceMode: workspaceMode);
  }

  /// Default-selection rule (SPEC-014A):
  ///
  ///  1. If [preferredWorkspaceId] is still in [memberships], keep it — an
  ///     explicit in-session selection must survive a silent refresh.
  ///  2. Otherwise prefer the deterministic personal workspace
  ///     (`user-{userId}-workspace`, matching the backend's own
  ///     `_provision_default_workspace` convention) if it's in the list.
  ///  3. Otherwise fall back to the first workspace the backend returned —
  ///     never a fabricated id; [memberships] is guaranteed non-empty by
  ///     the caller.
  static String _selectWorkspaceId({
    required List<WorkspaceSummary> memberships,
    required String? preferredWorkspaceId,
    required int userId,
  }) {
    final ids = memberships.map((w) => w.id).toSet();
    if (preferredWorkspaceId != null && ids.contains(preferredWorkspaceId)) {
      return preferredWorkspaceId;
    }
    final personalWorkspaceId = 'user-$userId-workspace';
    if (ids.contains(personalWorkspaceId)) return personalWorkspaceId;
    return memberships.first.id;
  }

  /// Switches the in-session selected workspace (SPEC-014A).
  ///
  /// Flutter — not the backend — owns which of the user's accessible
  /// workspaces is "current"; this is the one place that selection is
  /// written. [workspaceId] must already be one of [SessionData.workspaces]
  /// — selecting an id the backend hasn't confirmed membership for would
  /// let the client grant itself access the server never approved, which
  /// this deliberately cannot do (every workspace-scoped request is still
  /// independently authorized server-side regardless of what's selected
  /// here).
  void selectWorkspace(String workspaceId) {
    final current = state.valueOrNull;
    if (current == null) return;
    if (!current.workspaces.any((w) => w.id == workspaceId)) {
      throw StateError(
        'Cannot select workspace "$workspaceId": it is not in the '
        'authoritative /workspaces/mine list for the current session.',
      );
    }
    state = AsyncData(current.copyWith(workspaceId: workspaceId));
  }

  /// Re-fetches the authoritative workspace list and selects [workspaceId]
  /// from it. Used right after a successful invitation acceptance: the
  /// newly joined workspace won't appear in [SessionData.workspaces] until
  /// `/workspaces/mine` is re-fetched, and it must be selected as the
  /// current workspace once it does.
  Future<void> refreshWorkspacesAndSelect(String workspaceId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final memberships =
        await ref.read(workspaceRepositoryProvider).listMine(current.accessToken);
    if (!memberships.any((w) => w.id == workspaceId)) {
      throw StateError(
        'Expected workspace "$workspaceId" to appear in /workspaces/mine '
        'after acceptance, but it did not.',
      );
    }
    state = AsyncData(
      current.copyWith(workspaces: memberships, workspaceId: workspaceId),
    );
  }

  /// Re-fetches `GET /auth/me` and updates [SessionData.displayName] in
  /// place (SPEC-015A). Called right after a successful Profile rename so
  /// every reader of [sessionControllerProvider] — not just the Profile
  /// screen itself — sees the new name without requiring a logout/login.
  Future<void> refreshCurrentUser() async {
    final current = state.valueOrNull;
    if (current == null) return;
    final user = await ref.read(authRepositoryProvider).getCurrentUser();
    state = AsyncData(current.copyWith(displayName: user.displayName));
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

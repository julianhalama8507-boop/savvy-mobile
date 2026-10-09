import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/auth/data/token_storage.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

/// POL-57 Phase 3 — shared auth fakes for the PreAuth widget suite.
///
/// A separate, self-contained copy of the pattern already used by
/// `test/session_controller_test.dart` (not imported from there, to avoid
/// coupling an unrelated existing test file to this new suite). Runs the
/// real [SessionController] end to end (no network) — the PreAuth widget
/// tests need real `login`/`register` state transitions, not a
/// pre-resolved fake session.
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId = 100, this.displayName = 'Test User'});

  final int userId;
  final String displayName;

  /// When set, `register` throws this instead of succeeding.
  Object? nextRegisterError;

  /// When set, `login` throws this instead of succeeding.
  Object? nextLoginError;

  /// When set, `register` awaits this before resolving/throwing — lets a
  /// test hold a registration attempt "in flight" to prove a duplicate tap
  /// while loading performs no second call.
  Completer<void>? registerGate;

  int registerCallCount = 0;
  String? lastRegisterEmail;
  String? lastRegisterPassword;
  String? lastRegisterDisplayName;

  @override
  Future<AuthTokens> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    registerCallCount++;
    lastRegisterEmail = email;
    lastRegisterPassword = password;
    lastRegisterDisplayName = displayName;
    if (registerGate != null) await registerGate!.future;
    if (nextRegisterError != null) throw nextRegisterError!;
    return _tokens();
  }

  @override
  Future<AuthTokens> login({
    required String email,
    required String password,
  }) async {
    if (nextLoginError != null) throw nextLoginError!;
    return _tokens();
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async => _tokens();

  @override
  Future<void> logout(String refreshToken) async {}

  @override
  Future<AuthUser> me(String accessToken) async =>
      AuthUser(id: userId, email: 'test@example.com', displayName: displayName);

  @override
  Future<AuthUser> getCurrentUser() async =>
      AuthUser(id: userId, email: 'test@example.com', displayName: displayName);

  @override
  Future<AuthUser> updateDisplayName(String newDisplayName) async => AuthUser(
    id: userId,
    email: 'test@example.com',
    displayName: newDisplayName,
  );

  AuthTokens _tokens() => AuthTokens(
    userId: userId,
    accessToken: 'access-$userId',
    refreshToken: 'refresh-$userId',
    expiresAt: DateTime.now().add(const Duration(minutes: 30)),
  );
}

class FakeWorkspaceRepository implements WorkspaceRepository {
  FakeWorkspaceRepository([List<WorkspaceSummary>? memberships])
    : memberships = memberships ?? [_defaultWorkspace];

  List<WorkspaceSummary> memberships;

  static const _defaultWorkspace = WorkspaceSummary(
    id: 'user-100-workspace',
    name: "Test User's Workspace",
    mode: 'single',
    memberId: 'member-100',
    isOwnerRole: true,
  );

  @override
  Future<List<WorkspaceSummary>> listMine(String accessToken) async =>
      memberships;
}

class FakeTokenStorage implements TokenStorage {
  String? storedRefreshToken;
  int? storedUserId;

  @override
  Future<void> save({required String refreshToken, required int userId}) async {
    storedRefreshToken = refreshToken;
    storedUserId = userId;
  }

  @override
  Future<String?> readRefreshToken() async => storedRefreshToken;

  @override
  Future<int?> readUserId() async => storedUserId;

  @override
  Future<void> clear() async {
    storedRefreshToken = null;
    storedUserId = null;
  }
}

/// A [SessionController] that resolves immediately to `null`
/// (unauthenticated) — no stored token, no network.
class UnauthenticatedSessionController extends SessionController {
  @override
  Future<SessionData?> build() async => null;
}

/// A [SessionController] whose `build()` never completes — used to prove
/// [AppGate] renders its genuinely-loading surface for as long as session
/// resolution actually takes.
class NeverResolvingSessionController extends SessionController {
  @override
  Future<SessionData?> build() => Completer<SessionData?>().future;
}

/// Builds a [ProviderContainer] wired with [FakeAuthRepository],
/// [FakeWorkspaceRepository] and [FakeTokenStorage], running the real
/// [SessionController] (not overridden) so `login`/`register` exercise the
/// genuine state machine end to end.
ProviderContainer makePreAuthContainer({
  required FakeAuthRepository auth,
  FakeWorkspaceRepository? workspaces,
  FakeTokenStorage? storage,
}) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      workspaceRepositoryProvider.overrideWithValue(
        workspaces ?? FakeWorkspaceRepository(),
      ),
      tokenStorageProvider.overrideWithValue(storage ?? FakeTokenStorage()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

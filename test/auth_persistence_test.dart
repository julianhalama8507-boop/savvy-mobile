import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/auth/data/token_storage.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_auth_session.dart' show FakeTokenStorage;

/// POL-57 pre-beta pass — "do accounts persist?" proof.
///
/// The fake server below behaves like the real backend where it matters
/// for persistence: accounts and workspaces live SERVER-side, and
/// `/auth/refresh` ROTATES (a refresh token is single-use). A "restart" is
/// a brand-new [ProviderContainer] sharing only the [FakeTokenStorage]
/// (what the platform keychain survives) and the server.
class _Server implements AuthRepository, WorkspaceRepository {
  final Map<String, int> _userIdByEmail = {};
  final Map<int, String> _nameByUserId = {};
  final Set<String> _validRefreshTokens = {};
  int _nextUserId = 100;
  int _tokenCounter = 0;

  int registerCalls = 0;
  int loginCalls = 0;
  int refreshCalls = 0;

  /// When set, the next `/auth/refresh` throws this (then it clears).
  ApiException? failNextRefresh;

  /// When true, `/workspaces/mine` throws a transient error.
  bool workspacesDown = false;

  AuthTokens _issue(int userId) {
    final refresh = 'refresh-${_tokenCounter++}';
    _validRefreshTokens.add(refresh);
    return AuthTokens(
      userId: userId,
      accessToken: 'access-$userId-$_tokenCounter',
      refreshToken: refresh,
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
    );
  }

  @override
  Future<AuthTokens> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    registerCalls++;
    if (_userIdByEmail.containsKey(email)) {
      throw const ApiException(
        message: 'E-Mail bereits vergeben',
        statusCode: 409,
      );
    }
    final id = _nextUserId++;
    _userIdByEmail[email] = id;
    _nameByUserId[id] = displayName;
    return _issue(id);
  }

  @override
  Future<AuthTokens> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    final id = _userIdByEmail[email];
    if (id == null) {
      throw const ApiException(
        message: 'Ungültige Zugangsdaten',
        statusCode: 401,
      );
    }
    return _issue(id);
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    refreshCalls++;
    final failure = failNextRefresh;
    if (failure != null) {
      failNextRefresh = null;
      throw failure;
    }
    if (!_validRefreshTokens.remove(refreshToken)) {
      throw const ApiException(message: 'Sitzung abgelaufen', statusCode: 401);
    }
    final userId = int.parse(
      _userIdByEmail.entries.first.value.toString(),
    ); // single-user scenarios
    return _issue(userId);
  }

  @override
  Future<void> logout(String refreshToken) async =>
      _validRefreshTokens.remove(refreshToken);

  @override
  Future<AuthUser> me(String accessToken) async {
    final id = int.parse(accessToken.split('-')[1]);
    return AuthUser(
      id: id,
      email: 'x@example.com',
      displayName: _nameByUserId[id]!,
    );
  }

  @override
  Future<AuthUser> getCurrentUser() => throw UnimplementedError();

  @override
  Future<AuthUser> updateDisplayName(String newDisplayName) =>
      throw UnimplementedError();

  @override
  Future<List<WorkspaceSummary>> listMine(String accessToken) async {
    if (workspacesDown) {
      throw const ApiException(
        message: 'Backend nicht erreichbar',
        isConnectionError: true,
      );
    }
    final id = int.parse(accessToken.split('-')[1]);
    return [
      WorkspaceSummary(
        id: 'user-$id-workspace',
        name: 'WG',
        mode: 'single',
        memberId: 'member-$id',
        isOwnerRole: true,
      ),
    ];
  }
}

ProviderContainer _launch(_Server server, FakeTokenStorage storage) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(server),
      workspaceRepositoryProvider.overrideWithValue(server),
      tokenStorageProvider.overrideWithValue(storage),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('Scenario 1: register -> app killed -> restart restores the SAME '
      'account and workspace without registering again', () async {
    final server = _Server();
    final storage = FakeTokenStorage();

    final first = _launch(server, storage);
    await first.read(sessionControllerProvider.future);
    await first
        .read(sessionControllerProvider.notifier)
        .register(
          email: 'ada@example.com',
          password: 'super-secret',
          displayName: 'Ada',
        );
    final original = first.read(sessionControllerProvider).value!;
    expect(original.displayName, 'Ada');
    expect(storage.storedRefreshToken, isNotNull);

    // "Terminate app": everything in memory is gone; only storage + server
    // survive.
    first.dispose();
    final restarted = _launch(server, storage);
    final restored = await restarted.read(sessionControllerProvider.future);

    expect(restored, isNotNull);
    expect(restored!.userId, original.userId);
    expect(restored.workspaceId, original.workspaceId);
    expect(restored.displayName, 'Ada');
    expect(server.registerCalls, 1, reason: 'restore must never re-register');
    expect(server.loginCalls, 0);
  });

  test('a restored session keeps working across MANY restarts (rotation '
      'is persisted every time)', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final first = _launch(server, storage);
    await first.read(sessionControllerProvider.future);
    await first
        .read(sessionControllerProvider.notifier)
        .register(
          email: 'ada@example.com',
          password: 'super-secret',
          displayName: 'Ada',
        );
    final userId = first.read(sessionControllerProvider).value!.userId;
    first.dispose();

    for (var i = 0; i < 5; i++) {
      final c = _launch(server, storage);
      final s = await c.read(sessionControllerProvider.future);
      expect(s?.userId, userId, reason: 'restart #$i');
      c.dispose();
    }
    expect(server.registerCalls, 1);
  });

  test('Scenario 2: logout -> login with the same credentials returns the '
      'same account and workspace', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final c = _launch(server, storage);
    await c.read(sessionControllerProvider.future);
    final notifier = c.read(sessionControllerProvider.notifier);
    await notifier.register(
      email: 'ada@example.com',
      password: 'super-secret',
      displayName: 'Ada',
    );
    final original = c.read(sessionControllerProvider).value!;

    await notifier.logout();
    expect(c.read(sessionControllerProvider).value, isNull);
    expect(storage.storedRefreshToken, isNull);

    await notifier.login(email: 'ada@example.com', password: 'super-secret');
    final again = c.read(sessionControllerProvider).value!;
    expect(again.userId, original.userId);
    expect(again.workspaceId, original.workspaceId);
    expect(again.displayName, 'Ada');
    expect(server.registerCalls, 1);
  });

  test('Scenario 3: a FAILED network restore keeps the token, creates no '
      'account/workspace, and a retry restores the same account', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final first = _launch(server, storage);
    await first.read(sessionControllerProvider.future);
    await first
        .read(sessionControllerProvider.notifier)
        .register(
          email: 'ada@example.com',
          password: 'super-secret',
          displayName: 'Ada',
        );
    final userId = first.read(sessionControllerProvider).value!.userId;
    first.dispose();
    final tokenBefore = storage.storedRefreshToken;

    for (final failure in const [
      ApiException(
        message: 'Backend nicht erreichbar',
        isConnectionError: true,
      ),
      ApiException(
        message: 'Timeout',
        isConnectionError: true,
        isTimeout: true,
      ),
      ApiException(message: 'Serverfehler', statusCode: 503),
    ]) {
      server.failNextRefresh = failure;
      final offline = _launch(server, storage);
      await expectLater(
        offline.read(sessionControllerProvider.future),
        throwsA(isA<ApiException>()),
      );
      expect(offline.read(sessionControllerProvider).hasError, isTrue);
      expect(
        storage.storedRefreshToken,
        tokenBefore,
        reason: '${failure.message}: token must survive a transient failure',
      );
      expect(server.registerCalls, 1);
      expect(server.loginCalls, 0);
      offline.dispose();
    }

    // Network is back: the AppGate retry (invalidate -> build) restores.
    final online = _launch(server, storage);
    final restored = await online.read(sessionControllerProvider.future);
    expect(restored?.userId, userId);
    expect(server.registerCalls, 1);
  });

  test('a failure AFTER a successful (rotating) refresh still persists the '
      'new token, so the next launch is not locked out', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final first = _launch(server, storage);
    await first.read(sessionControllerProvider.future);
    await first
        .read(sessionControllerProvider.notifier)
        .register(
          email: 'ada@example.com',
          password: 'super-secret',
          displayName: 'Ada',
        );
    final userId = first.read(sessionControllerProvider).value!.userId;
    first.dispose();
    final oldToken = storage.storedRefreshToken;

    server.workspacesDown = true;
    final broken = _launch(server, storage);
    await expectLater(
      broken.read(sessionControllerProvider.future),
      throwsA(isA<ApiException>()),
    );
    // The server has already revoked the old token; the NEW one must be
    // what is stored now.
    expect(storage.storedRefreshToken, isNotNull);
    expect(storage.storedRefreshToken, isNot(oldToken));
    broken.dispose();

    server.workspacesDown = false;
    final recovered = _launch(server, storage);
    expect(
      (await recovered.read(sessionControllerProvider.future))?.userId,
      userId,
    );
  });

  test('Scenario 4: an expired/revoked token lands on clean Login, and the '
      'data is still there after a real login', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final first = _launch(server, storage);
    await first.read(sessionControllerProvider.future);
    await first
        .read(sessionControllerProvider.notifier)
        .register(
          email: 'ada@example.com',
          password: 'super-secret',
          displayName: 'Ada',
        );
    final original = first.read(sessionControllerProvider).value!;
    first.dispose();

    // Server-side revocation (e.g. logout elsewhere / expiry).
    server._validRefreshTokens.clear();

    final relaunch = _launch(server, storage);
    final state = await relaunch.read(sessionControllerProvider.future);
    expect(state, isNull, reason: 'clean Login, not an error card');
    expect(storage.storedRefreshToken, isNull);

    await relaunch
        .read(sessionControllerProvider.notifier)
        .login(email: 'ada@example.com', password: 'super-secret');
    final back = relaunch.read(sessionControllerProvider).value!;
    expect(back.userId, original.userId);
    expect(back.workspaceId, original.workspaceId);
    expect(back.displayName, 'Ada');
    expect(server.registerCalls, 1);
  });

  test('a transient failure during a silent 401 refresh keeps the current '
      'session instead of signing the user out', () async {
    final server = _Server();
    final storage = FakeTokenStorage();
    final c = _launch(server, storage);
    await c.read(sessionControllerProvider.future);
    final notifier = c.read(sessionControllerProvider.notifier);
    await notifier.register(
      email: 'ada@example.com',
      password: 'super-secret',
      displayName: 'Ada',
    );

    server.failNextRefresh = const ApiException(
      message: 'Backend nicht erreichbar',
      isConnectionError: true,
    );
    await notifier.handleUnauthorized();
    expect(c.read(sessionControllerProvider).value, isNotNull);
    expect(storage.storedRefreshToken, isNotNull);

    // A definitive rejection DOES sign out.
    server.failNextRefresh = const ApiException(
      message: 'abgelaufen',
      statusCode: 401,
    );
    await notifier.handleUnauthorized();
    expect(c.read(sessionControllerProvider).value, isNull);
    expect(storage.storedRefreshToken, isNull);
  });
}

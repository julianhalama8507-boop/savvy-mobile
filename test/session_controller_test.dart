import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/auth/data/token_storage.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_analytics.dart';

/// SPEC-014A — multi-workspace session bootstrap and in-session workspace
/// selection. No network: fake repositories are injected via provider
/// overrides, mirroring the pattern in `test/ai_controller_test.dart`.

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId = 7, this.displayName = 'Test User'});

  final int userId;
  final String displayName;
  int refreshCallCount = 0;

  /// SPEC-028: when set, `login`/`register` throw this instead of
  /// succeeding — lets a test exercise the `recoverable_error` boundary
  /// without needing a real Dio failure.
  Object? nextLoginError;

  /// POL-57 Phase 3: when set, `register` throws this instead of
  /// succeeding.
  Object? nextRegisterError;

  @override
  Future<AuthTokens> login({required String email, required String password}) async {
    if (nextLoginError != null) throw nextLoginError!;
    return _tokens();
  }

  @override
  Future<AuthTokens> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    if (nextRegisterError != null) throw nextRegisterError!;
    return _tokens();
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    refreshCallCount++;
    return _tokens();
  }

  @override
  Future<void> logout(String refreshToken) async {}

  @override
  Future<AuthUser> me(String accessToken) async =>
      AuthUser(id: userId, email: 'test@example.com', displayName: displayName);

  @override
  Future<AuthUser> getCurrentUser() async =>
      AuthUser(id: userId, email: 'test@example.com', displayName: displayName);

  @override
  Future<AuthUser> updateDisplayName(String newDisplayName) async =>
      AuthUser(id: userId, email: 'test@example.com', displayName: newDisplayName);

  AuthTokens _tokens() => AuthTokens(
        userId: userId,
        accessToken: 'access-$userId',
        refreshToken: 'refresh-$userId',
        expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      );
}

class FakeWorkspaceRepository implements WorkspaceRepository {
  FakeWorkspaceRepository(this.memberships);

  List<WorkspaceSummary> memberships;

  @override
  Future<List<WorkspaceSummary>> listMine(String accessToken) async => memberships;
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

WorkspaceSummary _personal(int userId, {bool owner = true}) => WorkspaceSummary(
      id: 'user-$userId-workspace',
      name: "User $userId's Workspace",
      mode: 'single',
      memberId: 'member-personal-$userId',
      isOwnerRole: owner,
    );

const _shared = WorkspaceSummary(
  id: 'shared-household',
  name: 'Shared Household',
  mode: 'shared',
  memberId: 'member-shared',
  isOwnerRole: false,
);

ProviderContainer makeContainer({
  required FakeAuthRepository auth,
  required FakeWorkspaceRepository workspaces,
  FakeTokenStorage? storage,
}) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      workspaceRepositoryProvider.overrideWithValue(workspaces),
      tokenStorageProvider.overrideWithValue(storage ?? FakeTokenStorage()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('session bootstrap — workspace discovery', () {
    test('a single accessible workspace is selected', () async {
      final auth = FakeAuthRepository(userId: 1);
      final workspaces = FakeWorkspaceRepository([_personal(1)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container.read(sessionControllerProvider.notifier).login(
            email: 'a@example.com',
            password: 'x',
          );

      final session = container.read(sessionControllerProvider).value!;
      expect(session.workspaceId, 'user-1-workspace');
      expect(session.workspaces, hasLength(1));
    });

    test('multiple accessible workspaces are all returned', () async {
      final auth = FakeAuthRepository(userId: 2);
      final workspaces = FakeWorkspaceRepository([_personal(2), _shared]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'b@example.com', password: 'x');

      final session = container.read(sessionControllerProvider).value!;
      expect(session.workspaces.map((w) => w.id), containsAll(['user-2-workspace', 'shared-household']));
    });

    test('personal default workspace is preferred when present', () async {
      final auth = FakeAuthRepository(userId: 3);
      // Deliberately out of order — the shared workspace comes first in the
      // list the backend returns.
      final workspaces = FakeWorkspaceRepository([_shared, _personal(3)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'c@example.com', password: 'x');

      expect(
        container.read(sessionControllerProvider).value!.workspaceId,
        'user-3-workspace',
      );
    });

    test('falls back to the first returned workspace when no personal one exists', () async {
      final auth = FakeAuthRepository(userId: 4);
      final workspaces = FakeWorkspaceRepository([_shared]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'd@example.com', password: 'x');

      expect(
        container.read(sessionControllerProvider).value!.workspaceId,
        'shared-household',
      );
    });

    test('zero accessible workspaces is a loud failure, never a fabricated id', () async {
      final auth = FakeAuthRepository(userId: 5);
      final workspaces = FakeWorkspaceRepository(const []);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'e@example.com', password: 'x');

      final state = container.read(sessionControllerProvider);
      expect(state.hasError, isTrue);
    });
  });

  group('in-session workspace selection', () {
    test('selectWorkspace switches to an already-accessible workspace', () async {
      final auth = FakeAuthRepository(userId: 6);
      final workspaces = FakeWorkspaceRepository([_personal(6), _shared]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'f@example.com', password: 'x');

      container.read(sessionControllerProvider.notifier).selectWorkspace('shared-household');

      expect(
        container.read(sessionControllerProvider).value!.workspaceId,
        'shared-household',
      );
    });

    test('selectWorkspace refuses an id the backend never confirmed', () async {
      final auth = FakeAuthRepository(userId: 7);
      final workspaces = FakeWorkspaceRepository([_personal(7)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'g@example.com', password: 'x');

      expect(
        () => container
            .read(sessionControllerProvider.notifier)
            .selectWorkspace('some-unconfirmed-workspace'),
        throwsStateError,
      );
    });

    test('a previously selected workspace survives a silent token refresh', () async {
      final auth = FakeAuthRepository(userId: 8);
      final workspaces = FakeWorkspaceRepository([_personal(8), _shared]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'h@example.com', password: 'x');
      container.read(sessionControllerProvider.notifier).selectWorkspace('shared-household');

      await container.read(sessionControllerProvider.notifier).handleUnauthorized();

      expect(
        container.read(sessionControllerProvider).value!.workspaceId,
        'shared-household',
      );
      expect(auth.refreshCallCount, 1);
    });

    test('refreshWorkspacesAndSelect picks up a newly joined workspace', () async {
      final auth = FakeAuthRepository(userId: 9);
      final workspaces = FakeWorkspaceRepository([_personal(9)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'i@example.com', password: 'x');

      // Simulate having just accepted an invitation: the backend now
      // reports the shared workspace too.
      workspaces.memberships = [_personal(9), _shared];
      await container
          .read(sessionControllerProvider.notifier)
          .refreshWorkspacesAndSelect('shared-household');

      final session = container.read(sessionControllerProvider).value!;
      expect(session.workspaceId, 'shared-household');
      expect(session.workspaces, hasLength(2));
    });

    test('logout clears the session entirely', () async {
      final auth = FakeAuthRepository(userId: 10);
      final workspaces = FakeWorkspaceRepository([_personal(10)]);
      final storage = FakeTokenStorage();
      final container = makeContainer(auth: auth, workspaces: workspaces, storage: storage);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'j@example.com', password: 'x');

      await container.read(sessionControllerProvider.notifier).logout();

      expect(container.read(sessionControllerProvider).value, isNull);
      expect(storage.storedRefreshToken, isNull);
    });
  });

  group('SPEC-028 analytics identity', () {
    late FakeAnalytics fake;

    setUp(() {
      fake = FakeAnalytics();
      analytics = fake;
    });

    tearDown(() {
      // Never leaves the process-wide singleton pointed at a test double
      // for any test file that runs after this one.
      analytics = const NoOpAnalytics();
    });

    test('login identifies with an opaque id derived from the numeric user id — '
        'never email or display name', () async {
      final auth = FakeAuthRepository(userId: 11);
      final workspaces = FakeWorkspaceRepository([_personal(11)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'k@example.com', password: 'x');

      expect(fake.identifyCalls, hasLength(1));
      final call = fake.identifyCalls.single;
      expect(call.userId, 'savvy_user_11');
      expect(call.userId, isNot(contains('@')));
      expect(call.workspaceMode, 'single');
    });

    test('register identifies AND fires signup_completed, only after the '
        'backend call succeeds', () async {
      final auth = FakeAuthRepository(userId: 12);
      final workspaces = FakeWorkspaceRepository([_personal(12)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container.read(sessionControllerProvider.notifier).register(
            email: 'l@example.com',
            password: 'x',
            displayName: 'Test',
          );

      expect(fake.identifyCalls, hasLength(1));
      expect(fake.captured, hasLength(1));
      expect(fake.captured.single, isA<SignupCompleted>());
    });

    test('a raw workspace_id never appears in an identify call', () async {
      final auth = FakeAuthRepository(userId: 13);
      final workspaces = FakeWorkspaceRepository([_personal(13), _shared]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'm@example.com', password: 'x');

      final call = fake.identifyCalls.single;
      expect(call.workspaceMode, isNot(contains('user-13-workspace')));
      expect(call.workspaceMode, 'single');
    });

    test('logout resets the analytics identity', () async {
      final auth = FakeAuthRepository(userId: 14);
      final workspaces = FakeWorkspaceRepository([_personal(14)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'n@example.com', password: 'x');
      expect(fake.resetCount, 0);

      await container.read(sessionControllerProvider.notifier).logout();

      expect(fake.resetCount, 1);
    });

    test('a silent token refresh re-identifies the SAME opaque id, never a '
        'different one', () async {
      final auth = FakeAuthRepository(userId: 15);
      final workspaces = FakeWorkspaceRepository([_personal(15)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'o@example.com', password: 'x');

      await container.read(sessionControllerProvider.notifier).handleUnauthorized();

      expect(fake.identifyCalls, hasLength(2));
      expect(fake.identifyCalls.map((c) => c.userId).toSet(), {'savvy_user_15'});
    });
  });

  group('SPEC-028 hardening: recoverable_error(auth) boundary', () {
    late FakeAnalytics fake;

    setUp(() => analytics = fake = FakeAnalytics());
    tearDown(() => analytics = const NoOpAnalytics());

    test('a genuine infrastructure failure on login emits '
        'recoverable_error(flow: auth, category: offline_or_connection)', () async {
      final auth = FakeAuthRepository(userId: 16)
        ..nextLoginError = const ApiException(message: 'x', isConnectionError: true);
      final workspaces = FakeWorkspaceRepository([_personal(16)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'p@example.com', password: 'x');

      final event = fake.captured.whereType<RecoverableErrorEvent>().single;
      expect(event.flow, RecoverableErrorFlow.auth);
      expect(event.category, RecoverableErrorCategory.offlineOrConnection);
    });

    test('a wrong-password (401) login failure never emits recoverable_error '
        '— an expected, already-handled outcome, not a reliability signal', () async {
      final auth = FakeAuthRepository(userId: 17)
        ..nextLoginError = const ApiException(message: 'x', statusCode: 401);
      final workspaces = FakeWorkspaceRepository([_personal(17)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'q@example.com', password: 'wrong');

      expect(fake.captured.whereType<RecoverableErrorEvent>(), isEmpty);
    });
  });

  group('POL-57 Phase 3: failed login/register preserve a previous value', () {
    // This is the exact contract AppGate.skipError relies on (see
    // AsyncView.skipError's doc comment): AsyncValue.when only reaches the
    // `error` branch when `hasError && (!hasValue || !skipError)`. Without
    // `hasValue == true` here, a failed login/register would make AppGate
    // swap the whole screen for the generic error/retry card instead of
    // leaving PreAuth mounted with an inline error.

    test('a failed login leaves state.hasError, state.hasValue AND '
        'state.value == null all simultaneously true', () async {
      final auth = FakeAuthRepository(userId: 18)
        ..nextLoginError = const ApiException(message: 'wrong password', statusCode: 401);
      final workspaces = FakeWorkspaceRepository([_personal(18)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 'r@example.com', password: 'wrong');

      final state = container.read(sessionControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.hasValue, isTrue);
      expect(state.value, isNull);
    });

    test('a failed register leaves state.hasError, state.hasValue AND '
        'state.value == null all simultaneously true', () async {
      final auth = FakeAuthRepository(userId: 19)
        ..nextRegisterError = const ApiException(message: 'email already taken');
      final workspaces = FakeWorkspaceRepository([_personal(19)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container.read(sessionControllerProvider.notifier).register(
            email: 's@example.com',
            password: 'x',
            displayName: 'Test',
          );

      final state = container.read(sessionControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.hasValue, isTrue);
      expect(state.value, isNull);
    });

    test('a successful login after a prior failed attempt still resolves '
        'to a real, non-null session (the fix does not mask success)', () async {
      final auth = FakeAuthRepository(userId: 20)
        ..nextLoginError = const ApiException(message: 'wrong password', statusCode: 401);
      final workspaces = FakeWorkspaceRepository([_personal(20)]);
      final container = makeContainer(auth: auth, workspaces: workspaces);

      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 't@example.com', password: 'wrong');
      expect(container.read(sessionControllerProvider).hasError, isTrue);

      auth.nextLoginError = null;
      await container
          .read(sessionControllerProvider.notifier)
          .login(email: 't@example.com', password: 'correct');

      final state = container.read(sessionControllerProvider);
      expect(state.hasError, isFalse);
      expect(state.value, isNotNull);
      expect(state.value!.workspaceId, 'user-20-workspace');
    });
  });
}

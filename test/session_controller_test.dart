import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/data/auth_repository.dart';
import 'package:savvy/features/auth/data/token_storage.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

/// SPEC-014A — multi-workspace session bootstrap and in-session workspace
/// selection. No network: fake repositories are injected via provider
/// overrides, mirroring the pattern in `test/ai_controller_test.dart`.

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.userId = 7, this.displayName = 'Test User'});

  final int userId;
  final String displayName;
  int refreshCallCount = 0;

  @override
  Future<AuthTokens> login({required String email, required String password}) async =>
      _tokens();

  @override
  Future<AuthTokens> register({
    required String email,
    required String password,
    required String displayName,
  }) async =>
      _tokens();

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
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

/// A [SessionController] that resolves synchronously to a fixed,
/// already-authenticated session — no secure storage, no network.
///
/// Controllers under test now read `activeWorkspaceIdProvider` /
/// `activeUserIdProvider`, both of which throw unless
/// `sessionControllerProvider` is `AsyncData` with a non-null value. Any
/// `ProviderContainer` built for a controller test that touches those
/// providers needs this override:
///
/// ```dart
/// ProviderContainer(overrides: [
///   sessionControllerProvider.overrideWith(FakeSessionController.new),
///   // ...the test's other repository overrides
/// ]);
/// ```
class FakeSessionController extends SessionController {
  @override
  Future<SessionData?> build() async => const SessionData(
        userId: 1,
        email: 'test@example.com',
        displayName: 'Test User',
        workspaceId: 'test-workspace',
        workspaces: [
          WorkspaceSummary(
            id: 'test-workspace',
            name: 'Test Workspace',
            mode: 'single',
            memberId: 'test-member',
            isOwnerRole: true,
          ),
        ],
        accessToken: 'fake-access-token',
        refreshToken: 'fake-refresh-token',
      );
}

/// Convenience override to drop straight into a `ProviderContainer`'s
/// `overrides:` list.
final fakeSessionOverride =
    sessionControllerProvider.overrideWith(FakeSessionController.new);

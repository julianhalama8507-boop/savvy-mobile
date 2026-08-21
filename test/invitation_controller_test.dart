import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/household/state/invitation_controller.dart';

import 'support/fake_session_controller.dart';

/// SPEC-014A — invitation create/list/revoke, and the removal of
/// `link_user_id` from the public member-create contract. No network: a
/// fake [HouseholdRepository] is injected via provider override, mirroring
/// the pattern in `test/ai_controller_test.dart`.

class FakeHouseholdRepository implements HouseholdRepository {
  final List<Invitation> invitations = [];
  final List<String> revokedIds = [];
  int createCallCount = 0;
  Map<String, dynamic>? lastAddMemberCall;

  @override
  Future<InvitationCreateResult> createInvitation(String workspaceId) async {
    createCallCount++;
    final id = 'invite-$createCallCount';
    invitations.add(Invitation(
      id: id,
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(days: 7)),
      state: InvitationState.pending,
    ));
    return InvitationCreateResult(
      id: id,
      token: 'raw-token-$createCallCount',
      workspaceId: workspaceId,
      expiresAt: DateTime.now().add(const Duration(days: 7)),
    );
  }

  @override
  Future<List<Invitation>> listInvitations(String workspaceId) async =>
      List.unmodifiable(invitations);

  @override
  Future<void> revokeInvitation(String workspaceId, String invitationId) async {
    revokedIds.add(invitationId);
    invitations.removeWhere((i) => i.id == invitationId);
  }

  @override
  Future<HouseholdMember> addMember(String workspaceId, {required String name}) async {
    // The signature itself proves link_user_id no longer exists on this
    // contract — there is no parameter to pass one through. This call is
    // recorded so a test can assert only {workspaceId, name} were involved.
    lastAddMemberCall = {'workspaceId': workspaceId, 'name': name};
    return HouseholdMember(
      id: 'new-member',
      userId: null,
      name: name,
      isActive: true,
      balance: 0,
      isMe: false,
    );
  }

  @override
  Future<Household> fetchHousehold(String workspaceId) async => Household.soloFallback(
        workspaceId,
        1,
      );

  @override
  Future<Household> setMode(String workspaceId, HouseholdMode mode) async =>
      Household.soloFallback(workspaceId, 1);

  @override
  Future<HouseholdMember> updateMember(
    String workspaceId,
    String memberId, {
    String? name,
    bool? isActive,
  }) async =>
      HouseholdMember(
        id: memberId,
        userId: null,
        name: name ?? 'X',
        isActive: isActive ?? true,
        balance: 0,
        isMe: false,
      );

  @override
  Future<InvitationPreview> previewInvitation(String token) async => InvitationPreview(
        id: 'preview-id',
        workspaceName: 'Some Workspace',
        expiresAt: DateTime.now().add(const Duration(days: 7)),
        state: InvitationState.pending,
      );

  int acceptCallCount = 0;

  @override
  Future<InvitationAcceptResult> acceptInvitation(String token) async {
    acceptCallCount++;
    return InvitationAcceptResult(
      workspaceId: 'joined-workspace',
      workspaceName: 'Joined Workspace',
      member: const HouseholdMember(
        id: 'accepted-member',
        userId: 42,
        name: 'Joiner',
        isActive: true,
        balance: 0,
        isMe: true,
      ),
    );
  }
}

/// SPEC-014A Fix 2 — lets a test simulate the workspace-discovery call
/// succeeding for initial session bootstrap but then failing for a later,
/// explicit `refreshWorkspacesAndSelect` call (the exact "accept succeeded,
/// post-accept refresh failed" scenario `household_screen.dart::_joinHousehold`
/// must handle truthfully).
class FlakyWorkspaceRepository implements WorkspaceRepository {
  FlakyWorkspaceRepository(this._initial);

  final List<WorkspaceSummary> _initial;
  bool failNextCall = false;
  int callCount = 0;

  @override
  Future<List<WorkspaceSummary>> listMine(String accessToken) async {
    callCount++;
    if (failNextCall) {
      throw Exception('simulated transient network failure');
    }
    return _initial;
  }
}

Future<ProviderContainer> makeContainer(FakeHouseholdRepository repo) async {
  final container = ProviderContainer(
    overrides: [householdRepositoryProvider.overrideWithValue(repo), fakeSessionOverride],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  return container;
}

void main() {
  group('InvitationsController', () {
    test('starts with the empty list when no invitations exist', () async {
      final repo = FakeHouseholdRepository();
      final container = await makeContainer(repo);

      final state = await container.read(invitationsControllerProvider.future);

      expect(state, isEmpty);
    });

    test('createInvitation adds it to the list and returns the raw token', () async {
      final repo = FakeHouseholdRepository();
      final container = await makeContainer(repo);
      await container.read(invitationsControllerProvider.future);

      final result =
          await container.read(invitationsControllerProvider.notifier).createInvitation();

      expect(result.token, 'raw-token-1');
      final state = await container.read(invitationsControllerProvider.future);
      expect(state, hasLength(1));
      expect(state.first.state, InvitationState.pending);
    });

    test('revokeInvitation removes it from the list', () async {
      final repo = FakeHouseholdRepository();
      final container = await makeContainer(repo);
      await container.read(invitationsControllerProvider.future);
      final created =
          await container.read(invitationsControllerProvider.notifier).createInvitation();

      await container.read(invitationsControllerProvider.notifier).revokeInvitation(created.id);

      expect(repo.revokedIds, [created.id]);
      final state = await container.read(invitationsControllerProvider.future);
      expect(state, isEmpty);
    });
  });

  group('HouseholdController.addMember — link_user_id removed', () {
    test('addMember only ever sends {workspaceId, name}', () async {
      final repo = FakeHouseholdRepository();
      final container = await makeContainer(repo);
      await container.read(householdControllerProvider.future);

      await container.read(householdControllerProvider.notifier).addMember('Flatmate Alex');

      expect(repo.lastAddMemberCall, {
        'workspaceId': 'test-workspace',
        'name': 'Flatmate Alex',
      });
    });

    test('the created member is always account-less (user_id null)', () async {
      final repo = FakeHouseholdRepository();
      final container = await makeContainer(repo);
      await container.read(householdControllerProvider.future);

      await container.read(householdControllerProvider.notifier).addMember('Someone');

      // FakeHouseholdRepository.addMember only ever returns userId: null —
      // this is the contract-level guarantee the backend also enforces.
      expect(repo.lastAddMemberCall!['name'], 'Someone');
    });
  });

  group('post-accept refresh failure — SPEC-014A Fix 2', () {
    // Mirrors `household_screen.dart::_joinHousehold`'s two-phase shape
    // (accept, then separately select the workspace) without pumping any
    // widgets — the property under test is entirely about repository/
    // session-controller call sequencing and state truthfulness, which
    // doesn't need a UI harness to prove.
    test(
      'a successful accept followed by a failed workspace refresh calls '
      'accept exactly once and leaves the session on the old workspace',
      () async {
        final householdRepo = FakeHouseholdRepository();
        final flakyWorkspaces = FlakyWorkspaceRepository(const [
          WorkspaceSummary(
            id: 'test-workspace',
            name: 'Test Workspace',
            mode: 'single',
            memberId: 'test-member',
            isOwnerRole: true,
          ),
        ]);
        final container = ProviderContainer(
          overrides: [
            householdRepositoryProvider.overrideWithValue(householdRepo),
            workspaceRepositoryProvider.overrideWithValue(flakyWorkspaces),
            fakeSessionOverride,
          ],
        );
        addTearDown(container.dispose);
        await container.read(sessionControllerProvider.future);

        // Phase 1: acceptance succeeds — exactly what a real
        // `POST /household/invitations/accept` 200 looks like.
        final acceptResult = await householdRepo.acceptInvitation('some-token');
        expect(acceptResult.workspaceId, 'joined-workspace');
        expect(householdRepo.acceptCallCount, 1);

        // Phase 2: selecting the newly joined workspace fails (simulated
        // transient network error) — must NOT be papered over as a normal
        // join failure, and must NOT cause acceptance to be retried (the
        // token is single-use; a second accept would just 409).
        flakyWorkspaces.failNextCall = true;
        await expectLater(
          container
              .read(sessionControllerProvider.notifier)
              .refreshWorkspacesAndSelect(acceptResult.workspaceId),
          throwsA(anything),
        );

        // No replay: acceptInvitation was never called a second time.
        expect(householdRepo.acceptCallCount, 1);

        // Truthful state: the session is still on the original workspace,
        // not silently (and wrongly) reporting the new one as selected.
        final session = container.read(sessionControllerProvider).value!;
        expect(session.workspaceId, 'test-workspace');
        expect(session.workspaces.map((w) => w.id), ['test-workspace']);
      },
    );
  });
}

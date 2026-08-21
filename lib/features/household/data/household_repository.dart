import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/household_models.dart';

/// Repository for the Shared Household / WG domain (SPEC-005 Goal 1) and,
/// since SPEC-014A, the real invitation/join flow.
///
/// Endpoints (`savvy/domain/household/router.py`):
///  * `GET    /household/{workspace_id}`
///  * `PATCH  /household/{workspace_id}`                     `{mode}`
///  * `POST   /household/{workspace_id}/members`             `{name}` — account-less only
///  * `PATCH  /household/{workspace_id}/members/{member_id}` `{name?, is_active?}`
///  * `POST   /household/{workspace_id}/invitations`
///  * `GET    /household/{workspace_id}/invitations`
///  * `DELETE /household/{workspace_id}/invitations/{invitation_id}`
///  * `POST   /household/invitations/preview` `{token}`
///  * `POST   /household/invitations/accept`  `{token}`
///
/// Note the deliberate absence of a 404 fallback. The previous WG code
/// swallowed 404s and fell back to local state, which is exactly why the
/// broken ledger path stayed invisible for two releases: a missing endpoint
/// looked identical to an empty household. Errors now propagate to the
/// AsyncView retry surface.
class HouseholdRepository {
  const HouseholdRepository(this._client);

  final ApiClient _client;

  Future<Household> fetchHousehold(String workspaceId) async {
    final json = await _client.getObject('/household/$workspaceId');
    return Household.fromJson(json);
  }

  Future<Household> setMode(String workspaceId, HouseholdMode mode) async {
    final json = await _client.patchObject(
      '/household/$workspaceId',
      body: {'mode': mode.apiValue},
    );
    return Household.fromJson(json);
  }

  /// Creates an account-less household member.
  ///
  /// SPEC-014A: direct account linking (the old `link_user_id` parameter)
  /// has been removed — real account membership is only ever created
  /// through [acceptInvitation]. This always creates a `user_id == null`
  /// member.
  Future<HouseholdMember> addMember(String workspaceId, {required String name}) async {
    final json = await _client.postObject(
      '/household/$workspaceId/members',
      body: {'name': name},
    );
    return HouseholdMember.fromJson(json);
  }

  /// Renames or (de)activates a member.
  ///
  /// Deactivating someone who still carries a balance is refused by the
  /// backend with 422 — settle first. The message is surfaced verbatim.
  Future<HouseholdMember> updateMember(
    String workspaceId,
    String memberId, {
    String? name,
    bool? isActive,
  }) async {
    final json = await _client.patchObject(
      '/household/$workspaceId/members/$memberId',
      body: {
        if (name != null) 'name': name,
        if (isActive != null) 'is_active': isActive,
      },
    );
    return HouseholdMember.fromJson(json);
  }

  /// Creates a 7-day, single-use invitation. Owner-only server-side. The
  /// raw [InvitationCreateResult.token] is returned exactly once — the
  /// caller is responsible for showing/sharing it immediately.
  Future<InvitationCreateResult> createInvitation(String workspaceId) async {
    final json = await _client.postObject('/household/$workspaceId/invitations');
    return InvitationCreateResult.fromJson(json);
  }

  /// Lists this workspace's invitations (owner-only). Never carries a raw
  /// token or its hash — see `InvitationOut` on the backend.
  Future<List<Invitation>> listInvitations(String workspaceId) async {
    final json = await _client.getList('/household/$workspaceId/invitations');
    return json.map((i) => Invitation.fromJson(i as Map<String, dynamic>)).toList();
  }

  /// Revokes a pending invitation (owner-only). Idempotent for an
  /// already-revoked invitation; the backend rejects revoking an
  /// already-accepted one with 409.
  Future<void> revokeInvitation(String workspaceId, String invitationId) async {
    await _client.delete('/household/$workspaceId/invitations/$invitationId');
  }

  /// Resolves an invitation token to safe preview data before the invitee
  /// commits to accepting. Does not require workspace membership.
  Future<InvitationPreview> previewInvitation(String token) async {
    final json = await _client.postObject(
      '/household/invitations/preview',
      body: {'token': token},
    );
    return InvitationPreview.fromJson(json);
  }

  /// Accepts an invitation, creating a real, account-linked membership for
  /// the currently authenticated user. The accepting identity is derived
  /// server-side from the JWT — nothing here carries a user or member id.
  Future<InvitationAcceptResult> acceptInvitation(String token) async {
    final json = await _client.postObject(
      '/household/invitations/accept',
      body: {'token': token},
    );
    return InvitationAcceptResult.fromJson(json);
  }
}

final householdRepositoryProvider = Provider<HouseholdRepository>(
  (ref) => HouseholdRepository(ref.watch(apiClientProvider)),
);

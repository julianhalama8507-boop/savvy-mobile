import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/household_models.dart';

/// Repository for the Shared Household / WG domain (SPEC-005 Goal 1).
///
/// Endpoints (`savvy/api/v1/routers/household.py`):
///  * `GET   /household/{workspace_id}`
///  * `PATCH /household/{workspace_id}`                     `{mode}`
///  * `POST  /household/{workspace_id}/members`             `{name, ...}`
///  * `PATCH /household/{workspace_id}/members/{member_id}` `{name?, is_active?}`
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

  Future<HouseholdMember> addMember(
    String workspaceId, {
    required String name,
    int? linkUserId,
  }) async {
    final json = await _client.postObject(
      '/household/$workspaceId/members',
      body: {
        'name': name,
        if (linkUserId != null) 'link_user_id': linkUserId,
      },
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
}

final householdRepositoryProvider = Provider<HouseholdRepository>(
  (ref) => HouseholdRepository(ref.watch(apiClientProvider)),
);

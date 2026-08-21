import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/auth_models.dart';

/// SPEC-014A: the authoritative workspace-discovery surface.
///
///  * `GET /workspaces/mine` (bearer) -> `List<WorkspaceSummary>`
///
/// This is the only source of truth for "which workspaces can this user
/// access" — see `savvy/domain/workspace/router.py::list_my_workspaces`.
/// [SessionController] is the only caller during normal operation; the
/// explicit [accessToken] parameter mirrors [AuthRepository.me] and exists
/// for the same reason: this is called during session bootstrap, before
/// the session layer's own ambient token is available.
class WorkspaceRepository {
  const WorkspaceRepository(this._client);

  final ApiClient _client;

  Future<List<WorkspaceSummary>> listMine(String accessToken) async {
    final json = await _client.getList(
      '/workspaces/mine',
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    return json
        .map((w) => WorkspaceSummary.fromJson(w as Map<String, dynamic>))
        .toList();
  }
}

final workspaceRepositoryProvider = Provider<WorkspaceRepository>(
  (ref) => WorkspaceRepository(ref.watch(apiClientProvider)),
);

/// Wire + in-app models for the auth/session layer.
///
/// Field names mirror the backend's actual Pydantic schemas exactly
/// (`savvy/auth/schemas.py`) — no renaming, no invented fields. Verified
/// against the live backend source before writing this file:
///
///  * `TokenResponse` — returned by `POST /auth/register`, `/auth/login`,
///    `/auth/refresh`: `{user_id, access_token, refresh_token, token_type,
///    expires_at}`.
///  * `UserOut` — returned by `GET /auth/me`: `{id, email, display_name}`.
library;

/// Raw token pair + acting-user id, exactly as `TokenResponse` returns it.
class AuthTokens {
  const AuthTokens({
    required this.userId,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  factory AuthTokens.fromJson(Map<String, dynamic> json) => AuthTokens(
        userId: json['user_id'] as int,
        accessToken: json['access_token'] as String,
        refreshToken: json['refresh_token'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );

  final int userId;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
}

/// `GET /auth/me`.
class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.displayName,
  });

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: json['id'] as int,
        email: json['email'] as String,
        displayName: json['display_name'] as String,
      );

  final int id;
  final String email;
  final String displayName;
}

/// One entry in the authoritative `GET /workspaces/mine` list (SPEC-014A).
///
/// Mirrors the backend's `WorkspaceSummaryOut` exactly — see
/// `savvy/domain/workspace/schemas.py`.
class WorkspaceSummary {
  const WorkspaceSummary({
    required this.id,
    required this.name,
    required this.mode,
    required this.memberId,
    required this.isOwnerRole,
  });

  final String id;
  final String name;
  final String mode;
  final String memberId;
  final bool isOwnerRole;

  factory WorkspaceSummary.fromJson(Map<String, dynamic> json) =>
      WorkspaceSummary(
        id: json['id'] as String,
        name: json['name'] as String,
        mode: json['mode'] as String,
        memberId: json['member_id'] as String,
        isOwnerRole: json['is_owner_role'] as bool,
      );
}

/// The single, authoritative "who is acting and where" object every
/// workspace-scoped provider in the app reads from.
///
/// SPEC-014A: the backend owns which workspaces a user can access
/// ([workspaces], fetched from the real `GET /workspaces/mine` list —
/// never guessed or fabricated); Flutter owns which of those accessible
/// workspaces is currently selected ([workspaceId]). [workspaceId] is
/// always a member of [workspaces] — enforced by
/// [SessionController._selectWorkspaceId] and
/// [SessionController.selectWorkspace], never assigned directly from
/// outside this file.
class SessionData {
  const SessionData({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.workspaceId,
    required this.workspaces,
    required this.accessToken,
    required this.refreshToken,
  });

  final int userId;
  final String email;
  final String displayName;
  final String workspaceId;
  final List<WorkspaceSummary> workspaces;
  final String accessToken;
  final String refreshToken;

  SessionData copyWith({
    String? displayName,
    String? workspaceId,
    List<WorkspaceSummary>? workspaces,
    String? accessToken,
    String? refreshToken,
  }) {
    return SessionData(
      userId: userId,
      email: email,
      displayName: displayName ?? this.displayName,
      workspaceId: workspaceId ?? this.workspaceId,
      workspaces: workspaces ?? this.workspaces,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
    );
  }
}

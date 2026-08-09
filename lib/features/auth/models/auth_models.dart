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

/// The single, authoritative "who is acting and where" object every
/// workspace-scoped provider in the app reads from.
///
/// [workspaceId] is never a compile-time constant: it is derived from the
/// authenticated [userId] (matching the backend's own deterministic
/// provisioning convention — see `_provision_default_workspace` in
/// `savvy/auth/router.py`) and then confirmed with a real, bearer-authed
/// `GET /workspaces/{id}` call. If that call fails, session resolution
/// fails loudly rather than falling back to a guess.
class SessionData {
  const SessionData({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.workspaceId,
    required this.accessToken,
    required this.refreshToken,
  });

  final int userId;
  final String email;
  final String displayName;
  final String workspaceId;
  final String accessToken;
  final String refreshToken;

  SessionData copyWith({
    String? accessToken,
    String? refreshToken,
  }) {
    return SessionData(
      userId: userId,
      email: email,
      displayName: displayName,
      workspaceId: workspaceId,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
    );
  }
}

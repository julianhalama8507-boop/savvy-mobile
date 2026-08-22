import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/auth_models.dart';

/// Repository for `/auth` — verified against the live backend
/// (`savvy/auth/router.py`, mounted with no prefix stripping in
/// `savvy/main.py`). None of these calls require a bearer token; that is
/// the whole point of them.
///
///  * `POST /auth/register` `{email, password, display_name}` -> [AuthTokens]
///  * `POST /auth/login`    `{email, password}`                -> [AuthTokens]
///  * `POST /auth/refresh`  `{refresh_token}`                   -> [AuthTokens]
///  * `POST /auth/logout`   `{refresh_token}`                   -> 204
///  * `GET  /auth/me`       (bearer)                             -> [AuthUser]
class AuthRepository {
  const AuthRepository(this._client);

  final ApiClient _client;

  Future<AuthTokens> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final json = await _client.postObject(
      '/auth/register',
      body: {
        'email': email,
        'password': password,
        'display_name': displayName,
      },
    );
    return AuthTokens.fromJson(json);
  }

  Future<AuthTokens> login({
    required String email,
    required String password,
  }) async {
    final json = await _client.postObject(
      '/auth/login',
      body: {'email': email, 'password': password},
    );
    return AuthTokens.fromJson(json);
  }

  Future<AuthTokens> refresh(String refreshToken) async {
    final json = await _client.postObject(
      '/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
    return AuthTokens.fromJson(json);
  }

  /// Best-effort: the backend treats an already-revoked/unknown token as
  /// success (204 either way), so callers never need to guard this.
  Future<void> logout(String refreshToken) async {
    await _client.postObject(
      '/auth/logout',
      body: {'refresh_token': refreshToken},
    );
  }

  /// Confirms an access token is still valid and returns the identity it
  /// resolves to. [accessToken] is passed explicitly (rather than relying
  /// on the ambient session token) because this is used during session
  /// bootstrap, before [SessionController]'s state holds the token yet.
  Future<AuthUser> me(String accessToken) async {
    final json = await _client.getObject(
      '/auth/me',
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    return AuthUser.fromJson(json);
  }

  /// `GET /auth/me` using the ambient session token (SPEC-015A Profile
  /// screen). Unlike [me], no explicit token is needed here — this is only
  /// ever called once a session already exists, so [ApiClient]'s own
  /// interceptor attaches the current access token.
  Future<AuthUser> getCurrentUser() async {
    final json = await _client.getObject('/auth/me');
    return AuthUser.fromJson(json);
  }

  /// `PATCH /auth/me` `{display_name}` -> [AuthUser] (SPEC-015A). Renames
  /// only the display name — email and password are untouched by this
  /// endpoint (see `savvy/auth/router.py::update_me`).
  Future<AuthUser> updateDisplayName(String displayName) async {
    final json = await _client.patchObject(
      '/auth/me',
      body: {'display_name': displayName},
    );
    return AuthUser.fromJson(json);
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(apiClientProvider)),
);

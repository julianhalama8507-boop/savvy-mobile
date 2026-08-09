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

  /// Confirms [workspaceId] is real and the token's owner is an active
  /// member of it, returning nothing beyond the confirmation itself — the
  /// caller only needs "did this succeed", not the full workspace payload.
  /// Throws [ApiException] (403/404) if the id is wrong, rather than the
  /// client silently accepting an unverified guess.
  Future<void> confirmWorkspace(String workspaceId, String accessToken) async {
    await _client.getObject(
      '/workspaces/$workspaceId',
      headers: {'Authorization': 'Bearer $accessToken'},
    );
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(apiClientProvider)),
);

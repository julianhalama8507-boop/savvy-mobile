import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists the refresh token (and the identity needed to resume a session
/// without re-hitting the network on every cold start) in the platform
/// keychain/keystore.
///
/// Deliberately **not** [SharedPreferences] — that store is plaintext on
/// disk and is already used elsewhere in this app for a local-only,
/// non-authoritative UX cache (onboarding resume). A refresh token is a
/// real credential and belongs in secure storage.
///
/// Only the refresh token is persisted. The access token is short-lived and
/// kept in memory only ([SessionController]'s state) — there is no benefit
/// to persisting it and every reason not to.
class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _refreshTokenKey = 'savvy.auth.refresh_token';
  static const _userIdKey = 'savvy.auth.user_id';

  Future<void> save({required String refreshToken, required int userId}) async {
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
    await _storage.write(key: _userIdKey, value: userId.toString());
  }

  Future<String?> readRefreshToken() => _storage.read(key: _refreshTokenKey);

  Future<int?> readUserId() async {
    final raw = await _storage.read(key: _userIdKey);
    if (raw == null) return null;
    return int.tryParse(raw);
  }

  Future<void> clear() async {
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _userIdKey);
  }
}

final tokenStorageProvider = Provider<TokenStorage>((ref) => TokenStorage());

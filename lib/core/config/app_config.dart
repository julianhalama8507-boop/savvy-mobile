/// Central runtime configuration for the Savvy mobile client.
///
/// The API base URL is configurable at build time via `--dart-define`:
///
/// ```sh
/// # iOS simulator / desktop / web (backend on the same machine):
/// flutter run --dart-define=SAVVY_API_BASE_URL=http://localhost:8000/api/v1
///
/// # Android emulator (host loopback is 10.0.2.2):
/// flutter run --dart-define=SAVVY_API_BASE_URL=http://10.0.2.2:8000/api/v1
/// ```
///
/// If no value is provided, [defaultBaseUrl] is used.
///
/// ## No secrets in this file (SPEC-005, Goal 5)
///
/// The client deliberately holds **no API keys**. `--dart-define` values are
/// compiled into the app bundle and can be recovered from a shipped APK/IPA
/// with `strings`, so they are not a secret store. Every credentialed call
/// goes through the backend (`/api/v1/integrations/...`), which resolves its
/// keys from the server environment — see `backend/.env.example`.
abstract final class AppConfig {
  /// Default target: local FastAPI backend.
  static const String defaultBaseUrl = 'http://localhost:8000/api/v1';

  /// Effective API base URL (no trailing slash).
  static const String apiBaseUrl = String.fromEnvironment(
    'SAVVY_API_BASE_URL',
    defaultValue: defaultBaseUrl,
  );

  /// MVP workspace scoping — auth plugs in later without touching this layer.
  static const String workspaceId = String.fromEnvironment(
    'SAVVY_WORKSPACE_ID',
    defaultValue: 'default-workspace',
  );

  /// The acting user inside the workspace.
  ///
  /// The backend attributes every write to this id (`?user_id=`) and uses it
  /// to decide item ownership and visibility. Until auth lands this is the
  /// MVP default user; a real session will supply it from a token claim and
  /// only [ApiClient] has to change.
  static const int currentUserId = int.fromEnvironment(
    'SAVVY_USER_ID',
    defaultValue: 1,
  );

  /// Network timeouts.
  static const Duration connectTimeout = Duration(seconds: 8);
  static const Duration receiveTimeout = Duration(seconds: 12);
}

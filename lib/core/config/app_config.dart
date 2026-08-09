/// Central runtime configuration for the Savvy mobile client.
///
/// The API base URL is configurable at build time via `--dart-define`:
///
/// ```sh
/// # iOS simulator / desktop / web (backend on the same machine):
/// flutter run --dart-define=SAVVY_API_BASE_URL=http://localhost:8000
///
/// # Android emulator (host loopback is 10.0.2.2):
/// flutter run --dart-define=SAVVY_API_BASE_URL=http://10.0.2.2:8000
/// ```
///
/// If no value is provided, [defaultBaseUrl] is used.
///
/// ## No `/api/v1` prefix — verified against the live backend
///
/// The backend mounts every router at its own top-level prefix directly on
/// the app (`/auth`, `/household`, `/workspaces`, `/onboarding`, `/today`,
/// `/finance`, `/meals`, `/nutrition`, `/ai`, `/products`, `/dev`) — see
/// `savvy/main.py`'s `app.include_router(...)` calls, none of which pass a
/// `prefix=`, and `FastAPI()` itself takes no `root_path` either. The
/// backend's own test suite confirms this by calling paths like
/// `client.post("/auth/login")` directly. A stale `/api/v1` suffix here
/// previously made every single request 404 before it could even reach
/// auth or workspace resolution — this is not cosmetic.
///
/// ## No secrets in this file (SPEC-005, Goal 5)
///
/// The client deliberately holds **no API keys**. `--dart-define` values are
/// compiled into the app bundle and can be recovered from a shipped APK/IPA
/// with `strings`, so they are not a secret store. Every credentialed call
/// goes through the backend (`/products/...`), which resolves its keys from
/// the server environment — see `backend/.env.example`.
abstract final class AppConfig {
  /// Default target: local FastAPI backend.
  static const String defaultBaseUrl = 'http://localhost:8000';

  /// Effective API base URL (no trailing slash).
  static const String apiBaseUrl = String.fromEnvironment(
    'SAVVY_API_BASE_URL',
    defaultValue: defaultBaseUrl,
  );

  /// Network timeouts.
  static const Duration connectTimeout = Duration(seconds: 8);
  static const Duration receiveTimeout = Duration(seconds: 12);
}

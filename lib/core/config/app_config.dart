import 'package:flutter/foundation.dart' show kReleaseMode;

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

  /// Hosts that only ever mean "this machine / the emulator host": a
  /// shipped (Release) app talking to one of them is a broken build, never a
  /// valid configuration.
  static const Set<String> _loopbackHosts = {
    'localhost',
    '127.0.0.1',
    '10.0.2.2',
    '10.0.3.2',
    '0.0.0.0',
    '::1',
  };

  /// Why [url] is not acceptable for a shipped build, or `null` when it is.
  ///
  /// Release builds must reach the real backend over HTTPS: no cleartext, no
  /// loopback / emulator-host address, no missing host. Debug and profile
  /// builds are not restricted (local development uses `http://localhost`).
  /// Pure and parameterised so it can be tested without a release compile.
  static String? apiBaseUrlProblem(String url, {required bool release}) {
    if (!release) return null;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) {
      return 'SAVVY_API_BASE_URL fehlt oder ist keine gültige Adresse.';
    }
    final host = uri.host.toLowerCase();
    if (_loopbackHosts.contains(host) || host.endsWith('.localhost')) {
      return 'SAVVY_API_BASE_URL zeigt auf $host. Ein Release-Build braucht '
          'die echte Backend-Adresse.';
    }
    if (uri.scheme != 'https') {
      return 'SAVVY_API_BASE_URL muss in einem Release-Build https verwenden.';
    }
    return null;
  }

  /// Problem with the API address compiled into THIS build, or `null`.
  /// Only ever non-null in a Release build (see [apiBaseUrlProblem]).
  static String? releaseConfigProblem() =>
      apiBaseUrlProblem(apiBaseUrl, release: kReleaseMode);

  /// Network timeouts.
  static const Duration connectTimeout = Duration(seconds: 8);
  static const Duration receiveTimeout = Duration(seconds: 12);

  // --- SPEC-028: observability configuration ------------------------------
  //
  // Same dart-define pattern as [apiBaseUrl] above, extended for the beta
  // analytics/crash-reporting gates. Every value here is either a build
  // classifier (environment/commit) or a vendor PUBLIC client identifier
  // (PostHog project API key, Sentry DSN) — both are designed by their
  // vendors to be safe to embed in a shipped client, exactly like this file
  // already carries no API secrets (see the class doc comment above). A
  // vendor SERVER-side secret (Sentry auth token, PostHog personal API key)
  // must never be added here — those belong only in CI release tooling.

  /// `dev` (default), `beta`, or `production` — a build classifier, never
  /// inferred from `kDebugMode` alone: a beta/TestFlight build is a release
  /// build, not a debug one, so it needs its own explicit value.
  static const String environment = String.fromEnvironment(
    'SAVVY_ENVIRONMENT',
    defaultValue: 'dev',
  );

  /// Build-time gate: `--dart-define=SAVVY_ANALYTICS_ENABLED=true`. Defaults
  /// to disabled, mirroring [crashReportingEnabled]'s own default-off
  /// contract — analytics must be an explicit per-build opt-in.
  static const bool analyticsEnabled = bool.fromEnvironment(
    'SAVVY_ANALYTICS_ENABLED',
    defaultValue: false,
  );

  /// PostHog project API key — a public, write-only client identifier by
  /// vendor design (safe to embed; see PostHog's own docs). Empty when
  /// unset, which [ObservabilityBootstrap] treats as "not configured".
  static const String posthogApiKey = String.fromEnvironment('SAVVY_POSTHOG_API_KEY');

  /// PostHog EU Cloud ingestion host. Defaults to the real EU endpoint so a
  /// build that sets the key but forgets the host still lands in the
  /// correct region rather than silently falling back to US Cloud.
  static const String posthogHost = String.fromEnvironment(
    'SAVVY_POSTHOG_HOST',
    defaultValue: 'https://eu.i.posthog.com',
  );

  /// Sentry DSN — a public client identifier by vendor design (the legacy
  /// "secret" half of a DSN is deprecated and ignored by current SDKs; see
  /// Sentry's own DSN docs). Empty when unset.
  static const String sentryDsn = String.fromEnvironment('SAVVY_SENTRY_DSN');

  /// Git commit SHA, injected by CI (`--dart-define=SAVVY_BUILD_SHA=$GITHUB_SHA`)
  /// — never hand-entered per release. Empty when not supplied (local dev
  /// builds), which [ReleaseMetadata] represents truthfully as "unknown"
  /// rather than a fabricated value.
  static const String buildSha = String.fromEnvironment('SAVVY_BUILD_SHA');
}

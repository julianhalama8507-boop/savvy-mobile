import 'package:flutter/foundation.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../config/app_config.dart';
import 'analytics.dart';
import 'crash_reporter.dart';
import 'release_metadata.dart';

/// SPEC-028: which subsystem owns AUTOMATIC (uncaught) Flutter/Dart/
/// platform error capture. See [ObservabilityBootstrap.run] and
/// [CrashReporter]'s class doc comment — EXPLICIT non-fatal capture
/// ([CrashReporter.recordError]) is unaffected by this and always
/// available in both modes.
enum CrashOwnership {
  /// The Sentry Flutter SDK's own default integrations
  /// (`FlutterErrorIntegration`/`OnErrorIntegration`, installed internally
  /// by `SentryFlutter.init` — public, documented, supported behavior)
  /// capture uncaught errors directly. POLAWARE installs NO manual
  /// `FlutterError.onError`/`PlatformDispatcher.instance.onError` hooks in
  /// this mode — there is nothing to double-capture with, by construction,
  /// because only one owner is ever wired at all.
  sentrySdk,

  /// POLAWARE's own `FlutterError.onError`/`PlatformDispatcher.instance.
  /// onError` hooks are installed, routing into [crashReporter] (a safe
  /// no-op unless something OTHER than Sentry's automatic ownership is
  /// wired). This is the same manual routing SPEC-023 originally shipped.
  manual,
}

/// SPEC-028: the single place that decides crash-reporting OWNERSHIP,
/// resolves release metadata, and installs the process-wide
/// [analytics]/[crashReporter] singletons.
///
/// [run] is called once from `main.dart`, wrapping the app's actual launch
/// callback — see that method's doc comment for the full lifecycle.
class ObservabilityBootstrap {
  const ObservabilityBootstrap._();

  /// Pure decision logic — no I/O, no SDK calls — so tests can exercise it
  /// directly (see `observability_bootstrap_test.dart`). Sentry only ever
  /// owns automatic capture when BOTH the build-time gate is on AND a real
  /// DSN is configured; missing either falls back to [CrashOwnership.manual]
  /// (whose [crashReporter] then stays the safe [NoOpCrashReporter] — see
  /// [run]).
  @visibleForTesting
  static CrashOwnership determineCrashOwnership({
    bool? crashReportingGateEnabled,
    String? sentryDsn,
  }) {
    final enabled = crashReportingGateEnabled ?? crashReportingEnabled;
    final dsn = sentryDsn ?? AppConfig.sentryDsn;
    return (enabled && dsn.isNotEmpty) ? CrashOwnership.sentrySdk : CrashOwnership.manual;
  }

  /// Resolves release metadata, configures analytics (an independent axis
  /// from crash ownership), decides [CrashOwnership], and then calls
  /// [appRunner] EXACTLY ONCE — either directly (manual ownership) or as
  /// Sentry Flutter's own supported `appRunner` callback (SDK ownership),
  /// per [determineCrashOwnership]. [appRunner] is expected to perform the
  /// app's own remaining startup (e.g. loading `SharedPreferences`) and
  /// call `runApp` itself — this method never calls `runApp`.
  ///
  /// Fail-safe: a `SentryFlutter.init` failure (thrown before it ever
  /// invokes [appRunner]) falls back to installing the manual hooks and
  /// calling [appRunner] directly — vendor unavailability must never
  /// prevent the app from starting (SPEC-028's network-resilience
  /// contract). The `appRan` guard below ensures [appRunner] still only
  /// ever runs once even in that fallback path.
  ///
  /// Every named parameter defaults to the real [AppConfig]/
  /// [crashReportingEnabled] value — `main.dart` never passes any of them;
  /// they exist purely so tests can exercise the gate/fallback LOGIC
  /// without a real `--dart-define` recompile or a real vendor endpoint.
  static Future<void> run(
    Future<void> Function() appRunner, {
    bool? analyticsEnabled,
    String? posthogApiKey,
    String? posthogHost,
    bool? crashReportingGateEnabled,
    String? sentryDsn,
    ReleaseMetadata? release,
  }) async {
    final resolvedRelease = release ?? await ReleaseMetadata.resolve();

    if (analyticsEnabled ?? AppConfig.analyticsEnabled) {
      final key = posthogApiKey ?? AppConfig.posthogApiKey;
      if (key.isEmpty) {
        _warnMisconfigured('Analytics', 'SAVVY_POSTHOG_API_KEY');
      } else {
        await _initPostHog(apiKey: key, host: posthogHost ?? AppConfig.posthogHost);
        analytics = PostHogAnalytics(resolvedRelease);
      }
    }

    final ownership = determineCrashOwnership(
      crashReportingGateEnabled: crashReportingGateEnabled,
      sentryDsn: sentryDsn,
    );

    if (ownership == CrashOwnership.manual) {
      final dsn = sentryDsn ?? AppConfig.sentryDsn;
      if ((crashReportingGateEnabled ?? crashReportingEnabled) && dsn.isEmpty) {
        _warnMisconfigured('Crash reporting', 'SAVVY_SENTRY_DSN');
      }
      _installManualUncaughtHooks();
      await appRunner();
      return;
    }

    // CrashOwnership.sentrySdk
    final dsn = sentryDsn ?? AppConfig.sentryDsn;
    var appRan = false;
    try {
      await SentryFlutter.init(
        (options) => _configureSentryOptions(options, dsn: dsn, release: resolvedRelease),
        appRunner: () async {
          appRan = true;
          // Sentry's own default integrations now own uncaught-error
          // capture (installed internally by the init call above via its
          // public, documented behavior) — crashReporter is still set so
          // EXPLICIT non-fatal capture works, but no manual hook is ever
          // installed in this branch.
          crashReporter = const SentryCrashReporter();
          await appRunner();
        },
      );
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('[ObservabilityBootstrap] Sentry init failed, falling back to manual '
            'crash-reporting ownership: $error\n$stackTrace');
      }
      if (!appRan) {
        _installManualUncaughtHooks();
        await appRunner();
      }
    }
  }

  /// The manual-ownership hooks — SPEC-023's original wiring, unchanged.
  /// Only ever installed when Sentry is NOT the configured owner (see
  /// [run]) — installing these alongside Sentry's own automatic
  /// integrations would capture every uncaught error twice.
  static void _installManualUncaughtHooks() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      crashReporter.recordFlutterError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      crashReporter.recordError(error, stack);
      return true;
    };
  }

  /// Test-only alias for [_configureSentryOptions] — the SPEC-028 freeze
  /// (plus the sentry_flutter 9.4.0 hotfix's `anrEnabled` addition) is
  /// otherwise unobservable from outside this file, since `SentryFlutter.
  /// init` never exposes the resolved options object back to the caller.
  @visibleForTesting
  static void configureSentryOptionsForTest(
    SentryFlutterOptions options, {
    required String dsn,
    required ReleaseMetadata release,
  }) => _configureSentryOptions(options, dsn: dsn, release: release);

  static void _configureSentryOptions(
    SentryFlutterOptions options, {
    required String dsn,
    required ReleaseMetadata release,
  }) {
    options.dsn = dsn;
    options.environment = release.environment;
    options.release = release.release;

    // --- SPEC-028 architecture freeze: performance/replay/PII OFF --------
    options.tracesSampleRate = 0;
    // ignore: experimental_member_use
    options.profilesSampleRate = 0;
    options.sendDefaultPii = false;
    options.attachScreenshot = false;
    // ignore: experimental_member_use
    options.attachViewHierarchy = false;
    // sentry_flutter 9.x defaults Android ANR (App Not Responding)
    // detection to on — explicitly kept off to preserve this freeze's
    // no-new-automatic-telemetry posture.
    options.anrEnabled = false;

    options.debug = kDebugMode;
  }

  static Future<void> _initPostHog({required String apiKey, required String host}) async {
    try {
      final config = PostHogConfig(apiKey)
        ..host = host
        // --- SPEC-028 architecture freeze: explicit privacy config -------
        ..sessionReplay = false
        ..surveys = false
        // No autocapture of any kind: only the explicit, typed `capture()`
        // calls in `analytics_events.dart`'s call sites ever reach PostHog.
        ..captureApplicationLifecycleEvents = false
        ..capturePushNotificationSubscriptions = false
        ..capturePushNotificationOpened = false
        // Feature flags are not used by SPEC-028 — disabling both removes
        // an otherwise-automatic `/flags` request at startup.
        ..sendFeatureFlagEvents = false
        ..preloadFeatureFlags = false
        ..debug = kDebugMode;
      await Posthog().setup(config);
    } catch (error, stackTrace) {
      // A PostHog SDK setup failure must never block app startup — it
      // silently leaves `analytics` unassigned (still the safe no-op),
      // exactly the same fail-safe contract as the missing-config branch
      // above.
      if (kDebugMode) debugPrint('[ObservabilityBootstrap] PostHog init failed: $error\n$stackTrace');
    }
  }

  /// `enabled=true` with missing required public config must be clearly
  /// detectable (SPEC-028's environment-gate contract) without ever
  /// throwing or exposing a secret — a debug-only log line, nothing else.
  static void _warnMisconfigured(String feature, String missingDefine) {
    if (kDebugMode) {
      debugPrint(
        '[ObservabilityBootstrap] $feature is enabled but $missingDefine is '
        'not set — falling back to the safe no-op provider.',
      );
    }
  }
}

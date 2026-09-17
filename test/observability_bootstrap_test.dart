import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/crash_reporter.dart';
import 'package:savvy/core/observability/observability_bootstrap.dart';
import 'package:savvy/core/observability/release_metadata.dart';

/// SPEC-028 hardening: replaces the previous private-Sentry-integration-
/// removal regression test. Every test here proves BEHAVIOR (which owner
/// ends up installed, whether `appRunner` ran, whether it ran exactly
/// once) using only the public [ObservabilityBootstrap] surface — none of
/// them import or reference any Sentry-internal class name.
///
/// None of these reach a real vendor endpoint: most cases here exercise the
/// FAIL-SAFE fallback path (missing key/DSN, so no SDK call happens at
/// all). The one case that DOES call the real `SentryFlutter.init` uses a
/// DSN under the IANA-reserved `.example` TLD (see [_fakeDsn]) and never
/// calls `Sentry.captureException`, so `init` only parses local options and
/// registers its own Dart-side hooks — confirmed empirically to complete
/// near-instantly with no network I/O, exactly the local-SDK-setup-only
/// behavior `ObservabilityBootstrap`'s own doc comment already promises.
const _release = ReleaseMetadata(
  appVersion: '1.0.0',
  buildNumber: '1',
  environment: 'dev',
  platform: 'android',
  buildSha: 'unknown',
);

/// A syntactically valid DSN whose host is under the IANA-reserved
/// `.example` TLD (RFC 2606) — guaranteed to never resolve to a real
/// server. `SentryFlutter.init` only PARSES this string; it performs no
/// DNS lookup or network I/O during init itself (confirmed empirically —
/// see this file's own tests below, which complete near-instantly), and
/// this test file never calls `Sentry.captureException`, so no request is
/// ever attempted against it.
const _fakeDsn = 'https://public@o0.ingest.sentry.example/0';

void main() {
  setUp(() {
    // Every test in this file installs its own hooks or leaves the
    // ambient ones untouched — start from a known, clean baseline so
    // ordering between tests never matters.
    FlutterError.onError = FlutterError.presentError;
    PlatformDispatcher.instance.onError = null;
  });

  tearDown(() {
    // ObservabilityBootstrap.run mutates process-wide singletons and the
    // ambient error hooks — every test must leave them exactly as every
    // other test file in the suite expects to find them.
    analytics = const NoOpAnalytics();
    crashReporter = const NoOpCrashReporter();
    FlutterError.onError = FlutterError.presentError;
    PlatformDispatcher.instance.onError = null;
  });

  group('determineCrashOwnership (pure decision logic)', () {
    test('disabled gate -> manual', () {
      expect(
        ObservabilityBootstrap.determineCrashOwnership(
          crashReportingGateEnabled: false,
          sentryDsn: 'https://public@example.invalid/1',
        ),
        CrashOwnership.manual,
      );
    });

    test('enabled gate but missing DSN -> manual (fail-safe)', () {
      expect(
        ObservabilityBootstrap.determineCrashOwnership(
          crashReportingGateEnabled: true,
          sentryDsn: '',
        ),
        CrashOwnership.manual,
      );
    });

    test('enabled gate AND a real DSN -> sentrySdk', () {
      expect(
        ObservabilityBootstrap.determineCrashOwnership(
          crashReportingGateEnabled: true,
          sentryDsn: 'https://public@example.invalid/1',
        ),
        CrashOwnership.sentrySdk,
      );
    });
  });

  group('ObservabilityBootstrap.run — telemetry disabled (default)', () {
    test('installs manual hooks, never touches PostHog/Sentry network, and '
        'invokes appRunner exactly once', () async {
      var runCount = 0;

      await ObservabilityBootstrap.run(
        () async => runCount++,
        analyticsEnabled: false,
        crashReportingGateEnabled: false,
        release: _release,
      );

      expect(runCount, 1);
      expect(analytics, isA<NoOpAnalytics>());
      expect(crashReporter, isA<NoOpCrashReporter>());
      // Manual ownership: the hooks ARE installed (SPEC-023's original
      // behavior preserved when Sentry isn't the owner).
      expect(FlutterError.onError, isNot(FlutterError.presentError));
      expect(PlatformDispatcher.instance.onError, isNotNull);
    });
  });

  group('ObservabilityBootstrap.run — enabled with missing required public '
      'config', () {
    test('analytics enabled but no PostHog key: falls back to NoOp, never '
        'throws, appRunner still runs exactly once', () async {
      var runCount = 0;

      await ObservabilityBootstrap.run(
        () async => runCount++,
        analyticsEnabled: true,
        posthogApiKey: '',
        crashReportingGateEnabled: false,
        release: _release,
      );

      expect(runCount, 1);
      expect(analytics, isA<NoOpAnalytics>());
    });

    test('crash reporting enabled but no Sentry DSN: manual ownership, '
        'appRunner still runs exactly once, never throws', () async {
      var runCount = 0;

      await ObservabilityBootstrap.run(
        () async => runCount++,
        analyticsEnabled: false,
        crashReportingGateEnabled: true,
        sentryDsn: '',
        release: _release,
      );

      expect(runCount, 1);
      expect(crashReporter, isA<NoOpCrashReporter>());
      // Missing DSN -> manual ownership -> manual hooks ARE installed.
      expect(FlutterError.onError, isNot(FlutterError.presentError));
    });
  });

  group('ownership is explicit and mutually exclusive', () {
    test('manual ownership installs the manual hooks', () async {
      await ObservabilityBootstrap.run(
        () async {},
        crashReportingGateEnabled: false,
        release: _release,
      );

      expect(FlutterError.onError, isNot(FlutterError.presentError));
      expect(PlatformDispatcher.instance.onError, isNotNull);
      expect(crashReporter, isA<NoOpCrashReporter>());
    });

    test('Sentry-owned ownership does NOT install the manual hooks, sets '
        'crashReporter to the real adapter, and calls appRunner exactly '
        'once — using only the public SentryFlutter.init/appRunner API, no '
        'private integration inspection', () async {
      var runCount = 0;

      await ObservabilityBootstrap.run(
        () async => runCount++,
        analyticsEnabled: false,
        crashReportingGateEnabled: true,
        sentryDsn: _fakeDsn,
        release: _release,
      );

      expect(runCount, 1);
      expect(crashReporter, isA<SentryCrashReporter>());

      // Behavioral proof, not private-class inspection: if
      // ObservabilityBootstrap had ALSO installed its own manual hooks
      // (the exact double-capture bug this hardening pass removes), they
      // would call `crashReporter.recordFlutterError`/`recordError`
      // synchronously — which would hit this spy. Sentry's OWN
      // integration (the sole real owner here) never routes through the
      // CrashReporter interface at all, so the spy is never touched.
      final spy = _SpyCrashReporter();
      crashReporter = spy;

      final flutterHandler = FlutterError.onError;
      expect(flutterHandler, isNotNull);
      flutterHandler!(FlutterErrorDetails(exception: Exception('probe')));
      expect(spy.recordFlutterErrorCallCount, 0);

      final platformHandler = PlatformDispatcher.instance.onError;
      expect(platformHandler, isNotNull);
      platformHandler!(Exception('probe'), StackTrace.current);
      expect(spy.recordErrorCallCount, 0);
    });
  });

  group('sentry_flutter 9.4.0 hotfix: no new automatic telemetry', () {
    test('_configureSentryOptions explicitly disables ANR detection '
        '(sentry_flutter 9.x defaults anrEnabled to true)', () {
      final options = SentryFlutterOptions();

      ObservabilityBootstrap.configureSentryOptionsForTest(
        options,
        dsn: _fakeDsn,
        release: _release,
      );

      expect(options.anrEnabled, isFalse);
      expect(options.tracesSampleRate, 0);
      expect(options.sendDefaultPii, isFalse);
      expect(options.attachScreenshot, isFalse);
    });
  });
}

class _SpyCrashReporter implements CrashReporter {
  int recordErrorCallCount = 0;
  int recordFlutterErrorCallCount = 0;

  @override
  void recordError(Object error, StackTrace? stackTrace, {String? context}) {
    recordErrorCallCount++;
  }

  @override
  void recordFlutterError(FlutterErrorDetails details) {
    recordFlutterErrorCallCount++;
  }
}

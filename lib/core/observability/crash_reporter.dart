import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Crash-reporting abstraction (SPEC-023, vendor wired in SPEC-028).
///
/// [SentryCrashReporter] is the real vendor implementation, installed by
/// [ObservabilityBootstrap] behind [crashReporter]. This interface is used
/// for two DIFFERENT things, deliberately kept explicit rather than
/// conflated (see `ObservabilityBootstrap.CrashOwnership`):
///
///  * EXPLICIT non-fatal capture ([recordError]) — application code
///    deliberately reporting a caught-but-notable failure. Always routed
///    through this interface, in every ownership mode.
///  * AUTOMATIC uncaught-error capture ([recordFlutterError], plus
///    [recordError] as called from `PlatformDispatcher.instance.onError`) —
///    only wired to POLAWARE's own manual hooks in `main.dart` when Sentry
///    itself is NOT the configured owner (see
///    `ObservabilityBootstrap.CrashOwnership.manual`). When Sentry owns
///    uncaught-error capture, its own SDK integrations handle this
///    automatically and POLAWARE's manual hooks are never installed at
///    all — see `ObservabilityBootstrap.run`.
abstract class CrashReporter {
  /// Records a non-fatal error. [context] must never contain user-entered
  /// free text, item/recipe names, receipt content, or any other sensitive
  /// payload (the same privacy rule SPEC-023 applies to analytics events).
  void recordError(Object error, StackTrace? stackTrace, {String? context});

  /// Records an uncaught Flutter framework error.
  void recordFlutterError(FlutterErrorDetails details);
}

/// The safe default: never performs network I/O. Used whenever crash
/// reporting is disabled (the default) and in every test — recording an
/// error must never have a network side effect during `flutter test`.
class NoOpCrashReporter implements CrashReporter {
  const NoOpCrashReporter();

  @override
  void recordError(Object error, StackTrace? stackTrace, {String? context}) {
    if (kDebugMode) {
      final suffix = context != null ? ' ($context)' : '';
      debugPrint('[CrashReporter:noop] $error$suffix');
    }
  }

  @override
  void recordFlutterError(FlutterErrorDetails details) {
    if (kDebugMode) {
      debugPrint('[CrashReporter:noop] ${details.exceptionAsString()}');
    }
  }
}

/// Build-time gate: `--dart-define=SAVVY_CRASH_REPORTING_ENABLED=true`.
/// Defaults to disabled — crash reporting must be an explicit per-build
/// opt-in, never on by default in dev/test.
///
/// DEFERRED: no vendor SDK is wired yet, even when this gate is true.
/// Wiring one needs a real DSN/API key Julian supplies via a build-time
/// secret; fabricating one is prohibited. Until then [crashReporter]
/// resolves to [NoOpCrashReporter] regardless of the gate, so flipping it
/// on today is a no-op — it only documents where a real implementation
/// plugs in.
const bool crashReportingEnabled = bool.fromEnvironment(
  'SAVVY_CRASH_REPORTING_ENABLED',
  defaultValue: false,
);

/// Sentry EU adapter (SPEC-028 architecture freeze).
///
/// Used for EXPLICIT non-fatal capture in every ownership mode — see
/// [CrashReporter]'s class doc comment. When Sentry also owns AUTOMATIC
/// uncaught-error capture (`ObservabilityBootstrap.CrashOwnership.sentrySdk`),
/// that automatic path goes through Sentry's OWN SDK integrations directly
/// (installed by `SentryFlutter.init` itself, using only its public,
/// documented `appRunner` lifecycle — see `ObservabilityBootstrap.run`),
/// never through this class's methods — so there is exactly one path per
/// uncaught error (Sentry's own integration) and exactly one path per
/// explicit call (this class), never both for the same error.
class SentryCrashReporter implements CrashReporter {
  const SentryCrashReporter();

  @override
  void recordError(Object error, StackTrace? stackTrace, {String? context}) {
    // Fire-and-forget: crash reporting must never throw into, or block, the
    // caller's own error-handling path (SPEC-028 network-resilience
    // contract). [context] is caller-supplied and, per this class's own
    // contract (inherited from [CrashReporter]), must already exclude any
    // free text/sensitive payload — this method trusts, never re-validates,
    // that contract, exactly like [NoOpCrashReporter] does.
    unawaited(
      Sentry.captureException(
        error,
        stackTrace: stackTrace,
        hint: context != null ? Hint.withMap({'context': context}) : null,
      ),
    );
  }

  @override
  void recordFlutterError(FlutterErrorDetails details) {
    unawaited(
      Sentry.captureException(
        details.exception,
        stackTrace: details.stack,
      ),
    );
  }
}

/// The process-wide crash reporter. [ObservabilityBootstrap] replaces this
/// with a real [SentryCrashReporter] when crash reporting is enabled AND a
/// DSN is configured — no other file changes. Deliberately NOT `final`:
/// unlike a Riverpod provider, this must be settable before `runApp` even
/// exists (see [analytics]'s identical, established pattern in
/// `analytics.dart`) — the only writer is [ObservabilityBootstrap], never
/// feature code.
CrashReporter crashReporter = const NoOpCrashReporter();

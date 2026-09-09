import 'package:flutter/foundation.dart';

/// Crash-reporting abstraction (SPEC-023).
///
/// No third-party crash SDK (Sentry, Crashlytics, ...) is wired yet: doing
/// so needs a real vendor DSN/API key, which is not safely available in
/// this environment and must never be fabricated (see CLAUDE.md "Secrets
/// and safety"). This interface plus the environment gate in this file are
/// the foundation a real vendor implementation plugs into later, behind
/// [crashReporter], without touching any call site.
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

/// The process-wide crash reporter. A real vendor implementation, once a
/// DSN is available, replaces this single line — no other file changes.
final CrashReporter crashReporter = const NoOpCrashReporter();

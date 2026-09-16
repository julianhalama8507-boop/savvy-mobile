import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/observability/crash_reporter.dart';

/// SPEC-023 — the crash-reporting foundation. [NoOpCrashReporter] must
/// never throw and must never perform network I/O (a `flutter test` run
/// must have zero network side effects from error recording).
void main() {
  group('NoOpCrashReporter', () {
    const reporter = NoOpCrashReporter();

    test('recordError never throws, with or without a stack trace/context', () {
      expect(() => reporter.recordError(Exception('boom'), StackTrace.current), returnsNormally);
      expect(() => reporter.recordError('plain error', null), returnsNormally);
      expect(
        () => reporter.recordError(Exception('boom'), StackTrace.current, context: 'unit-test'),
        returnsNormally,
      );
    });

    test('recordFlutterError never throws', () {
      final details = FlutterErrorDetails(exception: Exception('framework boom'));
      expect(() => reporter.recordFlutterError(details), returnsNormally);
    });
  });

  test('crash reporting is disabled by default (no --dart-define set)', () {
    expect(crashReportingEnabled, isFalse);
  });

  test('the process-wide crashReporter is the safe no-op by default', () {
    expect(crashReporter, isA<NoOpCrashReporter>());
  });

  group('SentryCrashReporter (SPEC-028)', () {
    const reporter = SentryCrashReporter();

    test('recordError never throws even when Sentry.init was never called — '
        'the Sentry Dart SDK\'s own documented uninitialized-no-op '
        'contract, exercised here so a `flutter test` run never gains a '
        'real network dependency', () {
      expect(() => reporter.recordError(Exception('boom'), StackTrace.current), returnsNormally);
      expect(
        () => reporter.recordError(Exception('boom'), StackTrace.current, context: 'unit-test'),
        returnsNormally,
      );
    });

    test('recordFlutterError never throws when uninitialized', () {
      final details = FlutterErrorDetails(exception: Exception('framework boom'));
      expect(() => reporter.recordFlutterError(details), returnsNormally);
    });
  });
}

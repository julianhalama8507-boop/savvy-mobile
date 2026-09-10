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

  test('the process-wide crashReporter is the safe no-op until a vendor is wired', () {
    expect(crashReporter, isA<NoOpCrashReporter>());
  });
}

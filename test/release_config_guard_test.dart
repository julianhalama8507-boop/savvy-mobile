import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/config/app_config.dart';
import 'package:savvy/main.dart';

void main() {
  group('apiBaseUrlProblem in a Release build', () {
    String? release(String url) => AppConfig.apiBaseUrlProblem(url, release: true);

    test('accepts an https backend address', () {
      expect(release('https://api.polaware.app'), isNull);
      expect(release('https://api.polaware.app/'), isNull);
      expect(release('https://staging.polaware.app:8443'), isNull);
    });

    test('rejects every loopback / emulator-host address', () {
      for (final url in [
        'https://localhost:8000',
        'http://localhost:8000',
        'http://127.0.0.1:8000',
        'https://127.0.0.1',
        'http://10.0.2.2:8000',
        'http://0.0.0.0:8000',
        'http://[::1]:8000',
        'https://dev.localhost',
      ]) {
        expect(release(url), isNotNull, reason: url);
      }
    });

    test('rejects cleartext http even for a real host', () {
      expect(release('http://api.polaware.app'), contains('https'));
    });

    test('rejects an empty or hostless address instead of falling back', () {
      expect(release(''), isNotNull);
      expect(release('not a url'), isNotNull);
      expect(release('https://'), isNotNull);
    });
  });

  test('debug and profile builds are not restricted', () {
    expect(AppConfig.apiBaseUrlProblem('http://localhost:8000', release: false), isNull);
    expect(AppConfig.apiBaseUrlProblem('http://10.0.2.2:8000', release: false), isNull);
  });

  test('the default address is the local backend, so only a debug build may use it', () {
    expect(AppConfig.defaultBaseUrl, 'http://localhost:8000');
    expect(AppConfig.apiBaseUrlProblem(AppConfig.defaultBaseUrl, release: true), isNotNull);
    // Under flutter test kReleaseMode is false: the compiled-in address is not blocked.
    expect(AppConfig.releaseConfigProblem(), isNull);
  });

  testWidgets('the config error screen states the problem and offers no app', (tester) async {
    await tester.pumpWidget(const ReleaseConfigErrorApp(problem: 'SAVVY_API_BASE_URL zeigt auf localhost.'));
    expect(find.byKey(const Key('release-config-error-title')), findsOneWidget);
    expect(find.textContaining('localhost'), findsOneWidget);
  });
}

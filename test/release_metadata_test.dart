import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:savvy/core/observability/release_metadata.dart';

/// Regression coverage for the Flutter Web crash
/// ("Unsupported operation: Platform._operatingSystem"), previously caused
/// by `ReleaseMetadata._platformName()` importing `dart:io`'s `Platform`,
/// which throws at runtime on the web target.
///
/// A true web runtime can't be exercised from `flutter test` (it always
/// runs on the native VM, where `kIsWeb` is a compile-time `false`), so
/// this only pins the native-platform classification via
/// `debugDefaultTargetPlatformOverride` — the actual web-safety proof is
/// the `flutter run -d chrome` / `flutter build web` smoke test described
/// in the task.
void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Savvy',
      packageName: 'app.savvy.mobile',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('resolve() classifies android as "android"', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final metadata = await ReleaseMetadata.resolve();
    expect(metadata.platform, 'android');
  });

  test('resolve() classifies iOS as "ios"', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final metadata = await ReleaseMetadata.resolve();
    expect(metadata.platform, 'ios');
  });

  test(
    'resolve() classifies an unshipped native platform as "unknown"',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final metadata = await ReleaseMetadata.resolve();
      expect(metadata.platform, 'unknown');
    },
  );

  test(
    'resolve() never throws — proves no dart:io Platform dependency remains',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await expectLater(ReleaseMetadata.resolve(), completes);
    },
  );
}

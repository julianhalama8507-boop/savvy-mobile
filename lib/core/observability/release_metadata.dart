import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config/app_config.dart';

/// SPEC-028: safe, technical build/release metadata — attached automatically
/// by the [Analytics]/[CrashReporter] provider adapters, never manually at
/// each call site (see class doc comments on those abstractions).
///
/// Every field here is a technical version/build/environment classifier,
/// never a business or personal fact — safe under the same allowlist that
/// governs every analytics event property (see `analytics_events.dart`).
class ReleaseMetadata {
  const ReleaseMetadata({
    required this.appVersion,
    required this.buildNumber,
    required this.environment,
    required this.platform,
    required this.buildSha,
  });

  /// e.g. `1.0.0` — from `package_info_plus`, which reads the SAME
  /// `pubspec.yaml`/native build config the app was actually built with, so
  /// this never drifts from a manually-duplicated constant.
  final String appVersion;

  /// e.g. `1` — see [appVersion].
  final String buildNumber;

  /// `dev` / `beta` / `production` — [AppConfig.environment].
  final String environment;

  /// `android` / `ios` / `web` / `unknown` (the last only on platforms this
  /// app does not ship on, e.g. a future desktop test target).
  final String platform;

  /// Git commit SHA if CI supplied one, else `'unknown'` — never fabricated
  /// (see [AppConfig.buildSha]'s doc comment).
  final String buildSha;

  /// Resolves real metadata via `package_info_plus` — the ONLY place in the
  /// app that calls it, so every consumer (analytics, crash reporting)
  /// shares one resolution instead of re-querying platform channels.
  static Future<ReleaseMetadata> resolve() async {
    final info = await PackageInfo.fromPlatform();
    return ReleaseMetadata(
      appVersion: info.version,
      buildNumber: info.buildNumber,
      environment: AppConfig.environment,
      platform: _platformName(),
      buildSha: AppConfig.buildSha.isEmpty ? 'unknown' : AppConfig.buildSha,
    );
  }

  static String _platformName() {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      default:
        return 'unknown';
    }
  }

  /// The `release` string vendors expect: `<version>+<build>`, matching the
  /// exact scheme every Flutter app's own `pubspec.yaml` `version:` field
  /// already uses (e.g. `1.0.0+1`) — no separate convention invented.
  String get release => '$appVersion+$buildNumber';
}

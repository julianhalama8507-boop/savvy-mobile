import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:posthog_flutter/posthog_flutter.dart';

import 'analytics_events.dart';
import 'release_metadata.dart';

/// SPEC-028: vendor-neutral product-analytics boundary.
///
/// Feature code depends ONLY on this interface — never on `posthog_flutter`
/// directly (see [PostHogAnalytics], the one file in this app allowed to
/// import it). The public surface is deliberately narrow: no generic
/// `Map<String, dynamic>` capture method, no screen-autocapture hook. Every
/// event is one of the closed, typed classes in `analytics_events.dart`.
abstract class Analytics {
  /// Records [event]. Implementations must never throw — a vendor/network
  /// failure must never surface into calling feature code (see
  /// [NoOpAnalytics] and [PostHogAnalytics]'s own internal fire-and-forget
  /// contract).
  void capture(AnalyticsEvent event);

  /// Associates all FUTURE events with [userId] — a stable, opaque,
  /// pseudonymous identifier derived from the internal numeric user id
  /// (never email/display name; see `SessionController`, the only caller).
  /// [workspaceMode] is the closed `single`/`shared` household-mode
  /// vocabulary already established by `HouseholdMode` — never a raw
  /// workspace id.
  void identify(String userId, {String? workspaceMode});

  /// Clears the current identity and returns to a fresh anonymous one —
  /// called on logout and before re-identifying a different account on the
  /// same device (see `SessionController.logout`/`handleUnauthorized`).
  void reset();
}

/// The safe default: performs no vendor calls and therefore no network I/O.
/// Used whenever analytics is disabled (the default) and in every test.
class NoOpAnalytics implements Analytics {
  const NoOpAnalytics();

  @override
  void capture(AnalyticsEvent event) {
    if (kDebugMode) debugPrint('[Analytics:noop] ${event.name} ${event.properties}');
  }

  @override
  void identify(String userId, {String? workspaceMode}) {
    if (kDebugMode) debugPrint('[Analytics:noop] identify $userId');
  }

  @override
  void reset() {
    if (kDebugMode) debugPrint('[Analytics:noop] reset');
  }
}

/// PostHog Cloud EU adapter (SPEC-028 architecture freeze). The ONLY file
/// that imports `posthog_flutter`.
///
/// [ObservabilityBootstrap] is the ONLY caller of the constructor — it is
/// responsible for having already called `Posthog().setup(...)` with
/// autocapture/session-replay/surveys/feature-flags all off (see that
/// class). This adapter itself never touches SDK setup, only the already-
/// initialized [Posthog] singleton's `capture`/`identify`/`reset` calls —
/// keeping it trivially unit-testable against a fake [PosthogFlutterSDK] if
/// ever needed, without requiring a real vendor endpoint.
class PostHogAnalytics implements Analytics {
  PostHogAnalytics(this._release);

  final ReleaseMetadata _release;

  Map<String, Object> get _releaseProperties => {
        'app_version': _release.appVersion,
        'build_number': _release.buildNumber,
        'environment': _release.environment,
        'platform': _release.platform,
        'build_sha': _release.buildSha,
      };

  /// Pure computation of exactly what [capture] sends as `properties` —
  /// exposed so `analytics_test.dart` can assert release metadata is
  /// attached automatically without touching the real `Posthog()` plugin
  /// singleton (SPEC-028's no-real-vendor-endpoint-in-unit-tests contract).
  @visibleForTesting
  Map<String, Object> mergedProperties(AnalyticsEvent event) => {
        ...event.properties.map((k, v) => MapEntry(k, v as Object)),
        ..._releaseProperties,
      };

  @override
  void capture(AnalyticsEvent event) {
    // Fire-and-forget: analytics must never block or fail the caller's own
    // action (SPEC-028 network-resilience contract). Any vendor-side
    // failure is swallowed here, never rethrown.
    unawaited(
      Posthog()
          .capture(eventName: event.name, properties: mergedProperties(event))
          .catchError((Object _) {}),
    );
  }

  @override
  void identify(String userId, {String? workspaceMode}) {
    unawaited(
      Posthog()
          .identify(
            userId: userId,
            userProperties: workspaceMode != null ? {'workspace_mode': workspaceMode} : null,
          )
          .catchError((Object _) {}),
    );
  }

  @override
  void reset() {
    unawaited(Posthog().reset().catchError((Object _) {}));
  }
}

/// The process-wide [Analytics] singleton. Mirrors `crashReporter`'s exact
/// established pattern (`crash_reporter.dart`) — a plain top-level
/// reference, defaulted to the safe no-op, mutated exactly once by
/// [ObservabilityBootstrap] before `runApp` and never reassigned by feature
/// code. Deliberately NOT a Riverpod provider: `main.dart`'s pre-`runApp`
/// setup (and, symmetrically, `ApiClient`'s plain-Dart error interceptor)
/// have no `WidgetRef`/`ProviderContainer` available at the point they need
/// this.
Analytics analytics = const NoOpAnalytics();

import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/core/observability/release_metadata.dart';
import 'package:savvy/features/today/models/today_models.dart';

/// SPEC-028: the privacy boundary this whole file exists to protect —
/// every property key any [AnalyticsEvent] can EVER produce, hand-audited
/// once here. Any event whose actual key set drifts from this list (a new
/// property added without updating the SPEC-028 allowlist, or — the real
/// risk — a forbidden field like `email`/`recipe_name`/`raw_exception`
/// sneaking in) fails the `_allowedKeys` test below.
const _allowedKeys = {
  'method', 'reason', 'stage', 'action_type', 'dismiss_reason', 'positive', 'category', 'flow',
};

const _forbiddenKeys = {
  'email', 'display_name', 'displayName', 'password', 'access_token', 'refresh_token',
  'receipt_content', 'barcode', 'recipe_name', 'item_name', 'free_text', 'amount',
  'calendar', 'request_body', 'response_body', 'exception_message', 'workspace_id',
  'title', 'reason_text', 'detail', 'url', 'query', 'message',
};

void main() {
  group('NoOpAnalytics', () {
    const noop = NoOpAnalytics();

    test('capture/identify/reset never throw', () {
      expect(() => noop.capture(const AppStarted()), returnsNormally);
      expect(() => noop.identify('savvy_user_1', workspaceMode: 'single'), returnsNormally);
      expect(() => noop.identify('savvy_user_1'), returnsNormally);
      expect(() => noop.reset(), returnsNormally);
    });

    test('the process-wide analytics singleton is the safe no-op by default', () {
      expect(analytics, isA<NoOpAnalytics>());
    });
  });

  group('typed event property allowlist', () {
    final events = <AnalyticsEvent>[
      const AppStarted(),
      const SignupCompleted(),
      const OnboardingStarted(),
      const OnboardingCompleted(),
      const PurchaseCaptureStarted(),
      const CaptureMethodSelected(CaptureMethod.receipt),
      const CaptureMethodSelected(CaptureMethod.barcode),
      const CaptureMethodSelected(CaptureMethod.manual),
      const CaptureDraftReady(),
      const CaptureConfirmed(),
      const CaptureFailed(stage: CaptureFailureStage.receiptExtraction, reason: CaptureFailureReason.timeout),
      const CaptureFailed(stage: CaptureFailureStage.confirmation, reason: CaptureFailureReason.conflict),
      const TodayOpened(),
      const RecommendationPresented(NextBestActionType.expiry),
      const RecommendationAccepted(NextBestActionType.plannedMeal),
      const RecommendationReplaced(NextBestActionType.recipeSuggestion),
      const RecommendationCompleted(NextBestActionType.plannedMeal),
      const RecommendationDismissed(NextBestActionType.expiry, DismissReason.notNow),
      const RecommendationFeedback(NextBestActionType.expiry, positive: true),
      const InviteStarted(),
      const InviteCompleted(),
      const WorkspaceJoined(),
      const RecoverableErrorEvent(RecoverableErrorFlow.auth, RecoverableErrorCategory.timeout),
      const RecoverableErrorEvent(RecoverableErrorFlow.today, RecoverableErrorCategory.offlineOrConnection),
      const RecoverableErrorEvent(RecoverableErrorFlow.onboarding, RecoverableErrorCategory.server),
      const RecoverableErrorEvent(RecoverableErrorFlow.household, RecoverableErrorCategory.timeout),
    ];

    test('every event name is present and non-empty', () {
      for (final event in events) {
        expect(event.name, isNotEmpty, reason: '${event.runtimeType} has no name');
      }
    });

    test('every property key belongs to the SPEC-028 allowlist', () {
      for (final event in events) {
        for (final key in event.properties.keys) {
          expect(
            _allowedKeys.contains(key),
            isTrue,
            reason: '${event.runtimeType} emitted un-allowlisted key "$key"',
          );
        }
      }
    });

    test('no forbidden field ever appears in any event payload', () {
      for (final event in events) {
        for (final forbidden in _forbiddenKeys) {
          expect(
            event.properties.containsKey(forbidden),
            isFalse,
            reason: '${event.runtimeType} must never carry "$forbidden"',
          );
        }
      }
    });

    test('every property value is a primitive (String, bool, or int) — never '
        'nested, never a raw object', () {
      for (final event in events) {
        for (final value in event.properties.values) {
          expect(
            value is String || value is bool || value is int,
            isTrue,
            reason: '${event.runtimeType} carries a non-primitive value: $value',
          );
        }
      }
    });

    test('RecommendationDismissed carries only the backend\'s own closed '
        'dismiss_reason vocabulary — never free text', () {
      const event = RecommendationDismissed(NextBestActionType.expiry, DismissReason.tooMuchEffort);
      expect(event.properties['dismiss_reason'], 'too_much_effort');
    });

    test('CaptureFailed never carries the backend detail/message text — only '
        'the closed stage + reason', () {
      const event = CaptureFailed(
        stage: CaptureFailureStage.confirmation,
        reason: CaptureFailureReason.server,
      );
      expect(event.properties, {'stage': 'confirmation', 'reason': 'server'});
    });

    test('RecoverableErrorEvent carries ONLY the closed flow + category — no '
        'raw exception text', () {
      const event = RecoverableErrorEvent(
        RecoverableErrorFlow.today,
        RecoverableErrorCategory.offlineOrConnection,
      );
      expect(event.properties.keys, {'flow', 'category'});
      expect(event.properties['flow'], 'today');
      expect(event.properties['category'], 'offlineOrConnection');
    });
  });

  group('SPEC-028 hardening: RecoverableErrorEvent.forFlow classification', () {
    test('genuine infrastructure failures (timeout/connection/server) are '
        'classified and emitted', () {
      const timeout = ApiException(message: 'x', isConnectionError: true, isTimeout: true);
      const offline = ApiException(message: 'x', isConnectionError: true);
      const server = ApiException(message: 'x', statusCode: 503);

      expect(
        RecoverableErrorEvent.forFlow(RecoverableErrorFlow.auth, timeout)?.category,
        RecoverableErrorCategory.timeout,
      );
      expect(
        RecoverableErrorEvent.forFlow(RecoverableErrorFlow.auth, offline)?.category,
        RecoverableErrorCategory.offlineOrConnection,
      );
      expect(
        RecoverableErrorEvent.forFlow(RecoverableErrorFlow.auth, server)?.category,
        RecoverableErrorCategory.server,
      );
    });

    test('expected/handled outcomes never produce an event — the whole '
        'point of this hardening pass', () {
      const unauthorized = ApiException(message: 'x', statusCode: 401);
      const forbidden = ApiException(message: 'x', statusCode: 403);
      const notFound = ApiException(message: 'x', statusCode: 404);
      const validation = ApiException(message: 'x', statusCode: 422);
      const cancelled = ApiException(message: 'x', isCancelled: true);

      for (final error in [unauthorized, forbidden, notFound, validation, cancelled]) {
        expect(
          RecoverableErrorEvent.forFlow(RecoverableErrorFlow.today, error),
          isNull,
          reason: '${error.statusCode} must never emit recoverable_error',
        );
      }
    });

    test('a non-ApiException failure is never classified here — that '
        'belongs to crash/error reporting instead', () {
      expect(
        RecoverableErrorEvent.forFlow(RecoverableErrorFlow.auth, StateError('boom')),
        isNull,
      );
    });
  });

  group('SPEC-028 hardening: CaptureFailed factories', () {
    test('forReceiptExtraction classifies a known gateway error code', () {
      final event = CaptureFailed.forReceiptExtraction(gatewayErrorCode: 'ai_timeout');
      expect(event.stage, CaptureFailureStage.receiptExtraction);
      expect(event.reason, CaptureFailureReason.timeout);
    });

    test('forReceiptExtraction classifies a thrown ApiException by its own '
        'gateway errorCode when present', () {
      final event = CaptureFailed.forReceiptExtraction(
        error: const ApiException(message: 'x', statusCode: 409, detail: {'code': 'ai_busy'}),
      );
      expect(event.stage, CaptureFailureStage.receiptExtraction);
      expect(event.reason, CaptureFailureReason.rateLimited);
    });

    test('forReceiptExtraction falls back to unknown for a non-ApiException', () {
      final event = CaptureFailed.forReceiptExtraction(error: Exception('boom'));
      expect(event.reason, CaptureFailureReason.unknown);
    });

    test('forConfirmation classifies conflict/validation/server distinctly', () {
      expect(
        CaptureFailed.forConfirmation(const ApiException(message: 'x', statusCode: 409)).reason,
        CaptureFailureReason.conflict,
      );
      expect(
        CaptureFailed.forConfirmation(const ApiException(message: 'x', statusCode: 422)).reason,
        CaptureFailureReason.validation,
      );
      expect(
        CaptureFailed.forConfirmation(const ApiException(message: 'x', statusCode: 500)).reason,
        CaptureFailureReason.server,
      );
      expect(
        CaptureFailed.forConfirmation(const ApiException(message: 'x', statusCode: 409)).stage,
        CaptureFailureStage.confirmation,
      );
    });
  });

  group('PostHogAnalytics release metadata', () {
    const release = ReleaseMetadata(
      appVersion: '1.0.0',
      buildNumber: '42',
      environment: 'beta',
      platform: 'android',
      buildSha: 'abc123',
    );

    test('release metadata is attached automatically — never at the call site', () {
      final adapter = PostHogAnalytics(release);
      final merged = adapter.mergedProperties(const TodayOpened());

      expect(merged['app_version'], '1.0.0');
      expect(merged['build_number'], '42');
      expect(merged['environment'], 'beta');
      expect(merged['platform'], 'android');
      expect(merged['build_sha'], 'abc123');
    });

    test('the event\'s own properties survive the merge', () {
      final adapter = PostHogAnalytics(release);
      final merged = adapter.mergedProperties(
        const RecommendationFeedback(NextBestActionType.expiry, positive: false),
      );

      expect(merged['action_type'], 'expiry');
      expect(merged['positive'], false);
    });
  });
}

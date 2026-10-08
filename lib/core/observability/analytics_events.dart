import '../network/api_exception.dart';
import '../../features/today/models/today_models.dart'
    show
        NextBestActionType,
        NextBestActionTypeWire,
        DismissReason,
        DismissReasonWire;

/// SPEC-028: the CLOSED, minimum beta event taxonomy. Every event Savvy may
/// ever send to a product-analytics vendor is one of the concrete classes
/// below — there is no path for feature code to construct an arbitrary
/// event name or attach an arbitrary property map (see [Analytics.capture]
/// and this file's own lack of any `Map<String, dynamic>`-taking
/// constructor).
///
/// Every property type here is drawn from the SPEC-028 allowlist only:
/// closed enum/string literal, bool, or a technical/opaque correlation id.
/// Forbidden data (free text, names, tokens, exact amounts, request/response
/// bodies, raw exception messages) has no field anywhere in this file —
/// that is the actual enforcement mechanism, not a convention a future
/// engineer has to remember.
sealed class AnalyticsEvent {
  const AnalyticsEvent();

  /// The canonical, closed event name PostHog receives.
  String get name;

  /// The ONLY properties sent alongside [name] — always a flat map of
  /// primitives (bool / String enum-name / int), never nested, never
  /// containing anything not explicitly listed on the concrete class below.
  Map<String, Object?> get properties => const {};
}

// --- Activation / onboarding -----------------------------------------------

/// Fired once per process launch, right after [ObservabilityBootstrap]
/// resolves — see `main.dart`.
final class AppStarted extends AnalyticsEvent {
  const AppStarted();
  @override
  String get name => 'app_started';
}

/// Fired only after `SessionController.register`'s backend call succeeds —
/// see that method.
final class SignupCompleted extends AnalyticsEvent {
  const SignupCompleted();
  @override
  String get name => 'signup_completed';
}

/// Fired once per onboarding flow entry — see
/// `OnboardingFlowController.build`.
final class OnboardingStarted extends AnalyticsEvent {
  const OnboardingStarted();
  @override
  String get name => 'onboarding_started';
}

/// Fired only after the backend onboarding-completion endpoint reports
/// `has_completed_onboarding: true` — see
/// `OnboardingStatusController.complete`. Onboarding answers/profile values
/// are never attached.
final class OnboardingCompleted extends AnalyticsEvent {
  const OnboardingCompleted();
  @override
  String get name => 'onboarding_completed';
}

// --- Capture -----------------------------------------------------------

/// Closed vocabulary for [CaptureMethodSelected] — the three (and only
/// three) Purchase Capture entry points (SPEC-024).
enum CaptureMethod { receipt, barcode, manual }

/// Fired once per Capture Purchase screen entry — see
/// `PurchaseCaptureScreen`'s `initState`.
final class PurchaseCaptureStarted extends AnalyticsEvent {
  const PurchaseCaptureStarted();
  @override
  String get name => 'purchase_capture_started';
}

final class CaptureMethodSelected extends AnalyticsEvent {
  const CaptureMethodSelected(this.method);
  final CaptureMethod method;
  @override
  String get name => 'capture_method_selected';
  @override
  Map<String, Object?> get properties => {'method': method.name};
}

/// Fired when receipt extraction produces at least one draft line ready for
/// review — see `PurchaseDraftController.startReceiptExtraction`. Never
/// carries any of the extracted item/merchant content itself.
final class CaptureDraftReady extends AnalyticsEvent {
  const CaptureDraftReady();
  @override
  String get name => 'capture_draft_ready';
}

/// Fired only after the canonical `POST /purchases/{workspace_id}` succeeds
/// — see `PurchaseDraftController.confirm`. Non-authoritative mirror; the
/// `PurchaseTransaction` row itself remains the metric-of-record.
final class CaptureConfirmed extends AnalyticsEvent {
  const CaptureConfirmed();
  @override
  String get name => 'capture_confirmed';
}

/// SPEC-028 hardening: the capture flow can fail at two structurally
/// different points — see `PurchaseDraftController`'s `startReceiptExtraction`
/// (AI gateway call) and `confirm` (canonical purchase creation). Folding
/// both into one undifferentiated `capture_failed` undercounted receipt
/// failures against `purchase_capture_started` in the original beta metric
/// — this closed stage dimension fixes that without adding a second event.
enum CaptureFailureStage { receiptExtraction, confirmation }

/// Closed, safe failure vocabulary — derived only from already-bounded,
/// closed inputs: the receipt gateway's own closed `errorCode` vocabulary
/// (see [CaptureFailed.forReceiptExtraction]) and [ApiException]'s own
/// bounded fields (see [CaptureFailed.forConfirmation]). Never the
/// backend's free-text `detail` or a raw exception message/string.
enum CaptureFailureReason {
  timeout,
  offlineOrConnection,
  rateLimited,
  providerUnavailable,
  conflict,
  validation,
  server,
  unknown,
}

final class CaptureFailed extends AnalyticsEvent {
  const CaptureFailed({required this.stage, required this.reason});
  final CaptureFailureStage stage;
  final CaptureFailureReason reason;
  @override
  String get name => 'capture_failed';
  @override
  Map<String, Object?> get properties => {
    'stage': stage.name,
    'reason': reason.name,
  };

  /// The receipt/AI gateway's own closed `errorCode` vocabulary (see
  /// `PurchasesRepository`/`ReceiptDraftResult.errorCode` and
  /// `PurchaseDraftController._messageForGatewayCode`, the existing,
  /// already-bounded set this mirrors) — never an arbitrary string.
  static CaptureFailureReason _reasonForGatewayCode(String? code) =>
      switch (code) {
        'ai_disabled' => CaptureFailureReason.providerUnavailable,
        'ai_timeout' => CaptureFailureReason.timeout,
        'ai_provider_error' => CaptureFailureReason.providerUnavailable,
        'ai_busy' => CaptureFailureReason.rateLimited,
        'ai_debounced' => CaptureFailureReason.rateLimited,
        'ai_rate_limited' => CaptureFailureReason.rateLimited,
        _ => CaptureFailureReason.unknown,
      };

  /// Builds the `receipt_extraction`-stage event. [gatewayErrorCode] is the
  /// gateway's own closed code when the call returned a degraded/
  /// `unavailable` result (see `ReceiptDraftResult.isUnavailable`) rather
  /// than throwing; [error] is the thrown exception when the extraction
  /// call itself failed outright. Exactly one of the two is ever non-null
  /// at a real call site.
  factory CaptureFailed.forReceiptExtraction({
    String? gatewayErrorCode,
    Object? error,
  }) {
    if (gatewayErrorCode != null) {
      return CaptureFailed(
        stage: CaptureFailureStage.receiptExtraction,
        reason: _reasonForGatewayCode(gatewayErrorCode),
      );
    }
    if (error is ApiException) {
      final reason =
          error.errorCode != null
              ? _reasonForGatewayCode(error.errorCode)
              : _reasonForNetworkFailure(error);
      return CaptureFailed(
        stage: CaptureFailureStage.receiptExtraction,
        reason: reason,
      );
    }
    return const CaptureFailed(
      stage: CaptureFailureStage.receiptExtraction,
      reason: CaptureFailureReason.unknown,
    );
  }

  /// Builds the `confirmation`-stage event — see
  /// `PurchaseDraftController.confirm`'s catch blocks, the only caller.
  factory CaptureFailed.forConfirmation(Object error) {
    if (error is ApiException) {
      if (error.isConflict) {
        return const CaptureFailed(
          stage: CaptureFailureStage.confirmation,
          reason: CaptureFailureReason.conflict,
        );
      }
      if (error.isValidationError) {
        return const CaptureFailed(
          stage: CaptureFailureStage.confirmation,
          reason: CaptureFailureReason.validation,
        );
      }
      return CaptureFailed(
        stage: CaptureFailureStage.confirmation,
        reason: _reasonForNetworkFailure(error),
      );
    }
    return const CaptureFailed(
      stage: CaptureFailureStage.confirmation,
      reason: CaptureFailureReason.unknown,
    );
  }

  static CaptureFailureReason _reasonForNetworkFailure(ApiException e) {
    if (e.isTimeout) return CaptureFailureReason.timeout;
    if (e.isConnectionError) return CaptureFailureReason.offlineOrConnection;
    if (e.statusCode != null && e.statusCode! >= 500) {
      return CaptureFailureReason.server;
    }
    return CaptureFailureReason.unknown;
  }
}

// --- Today / decision --------------------------------------------------

/// Fired once per Today tab mount — see `TodayScreen`'s `initState`. Mobile
/// UX truth only; the backend has no "screen opened" concept.
final class TodayOpened extends AnalyticsEvent {
  const TodayOpened();
  @override
  String get name => 'today_opened';
}

/// Base for the five Today Action Lifecycle mirrors — every one of them
/// carries only the backend's own closed `action_type` vocabulary
/// ([NextBestActionType]), never recommendation title/reason/consequence
/// text. See `TodayController` for the exact boundary each one fires from:
/// always AFTER the corresponding `TodayRepository` call has already
/// succeeded — never speculatively, never on a failed/pending call.
sealed class TodayLifecycleMirrorEvent extends AnalyticsEvent {
  const TodayLifecycleMirrorEvent(this.actionType);
  final NextBestActionType actionType;
  @override
  Map<String, Object?> get properties => {'action_type': actionType.wireValue};
}

final class RecommendationPresented extends TodayLifecycleMirrorEvent {
  const RecommendationPresented(super.actionType);
  @override
  String get name => 'recommendation_presented';
}

final class RecommendationAccepted extends TodayLifecycleMirrorEvent {
  const RecommendationAccepted(super.actionType);
  @override
  String get name => 'recommendation_accepted';
}

final class RecommendationReplaced extends TodayLifecycleMirrorEvent {
  const RecommendationReplaced(super.actionType);
  @override
  String get name => 'recommendation_replaced';
}

/// Fired only when `TodayActionAcceptResult.completed == true` — today that
/// is exclusively `planned_meal` (see `TodayRepository.accept`'s doc
/// comment); every other action type never fires this.
final class RecommendationCompleted extends TodayLifecycleMirrorEvent {
  const RecommendationCompleted(super.actionType);
  @override
  String get name => 'recommendation_completed';
}

final class RecommendationDismissed extends TodayLifecycleMirrorEvent {
  const RecommendationDismissed(super.actionType, this.reason);
  final DismissReason reason;
  @override
  String get name => 'recommendation_dismissed';
  @override
  Map<String, Object?> get properties => {
    ...super.properties,
    'dismiss_reason': reason.wireValue,
  };
}

final class RecommendationFeedback extends TodayLifecycleMirrorEvent {
  const RecommendationFeedback(super.actionType, {required this.positive});
  final bool positive;
  @override
  String get name => 'recommendation_feedback';
  @override
  Map<String, Object?> get properties => {
    ...super.properties,
    'positive': positive,
  };
}

// --- Household -----------------------------------------------------------

/// Fired at the deterministic start of the invite-creation flow — see
/// `HouseholdScreen._invitePerson`.
final class InviteStarted extends AnalyticsEvent {
  const InviteStarted();
  @override
  String get name => 'invite_started';
}

/// Fired when the user actually completes the app's one invite-sharing
/// action — copying the invitation code — see
/// `HouseholdScreen`'s "Kopieren" button. Never carries the token itself.
final class InviteCompleted extends AnalyticsEvent {
  const InviteCompleted();
  @override
  String get name => 'invite_completed';
}

/// Fired only after `POST /household/invitations/accept` succeeds — see
/// `_JoinHouseholdDialogState._accept`. Mirror of the backend's
/// authoritative membership fact; never carries the token, workspace id, or
/// any name.
final class WorkspaceJoined extends AnalyticsEvent {
  const WorkspaceJoined();
  @override
  String get name => 'workspace_joined';
}

// --- Reliability -----------------------------------------------------------
//
// SPEC-028 hardening: `recoverable_error` is deliberately NOT emitted from
// `ApiClient`'s generic error-mapping chokepoint any more — a first attempt
// at that (every `DioException` -> one analytics event) proved too noisy in
// practice: background/cross-domain sync calls that fail for ordinary,
// expected reasons (a test double pointed at a refused port, a stale
// session mid-refresh, ...) are not a "recoverable error" a beta dashboard
// should count, and conflating them with genuine user-facing reliability
// failures would poison the metric. `recoverable_error` is now only ever
// constructed at a specific, named, user-facing action boundary via
// [RecoverableErrorEvent.forFlow] — see `SessionController`,
// `TodayController`, `OnboardingFlowController`, `HouseholdScreen` for the
// four call sites.

/// Closed vocabulary of the meaningful user-facing actions this event may
/// ever attribute a failure to — never a raw route/screen name.
enum RecoverableErrorFlow { auth, today, onboarding, household }

/// Deliberately narrow: only genuine INFRASTRUCTURE failures a beta
/// reliability dashboard should count. `unauthorized`/`forbidden`/
/// `notFound`/`validation`/cancellation are expected, already-handled
/// outcomes (a wrong password, a stale token, a 404) — counting them here
/// would poison the metric with non-reliability noise, so
/// [RecoverableErrorEvent.forFlow] never produces an event for them at all
/// (see that factory's `null` return).
enum RecoverableErrorCategory { timeout, offlineOrConnection, server }

final class RecoverableErrorEvent extends AnalyticsEvent {
  const RecoverableErrorEvent(this.flow, this.category);
  final RecoverableErrorFlow flow;
  final RecoverableErrorCategory category;
  @override
  String get name => 'recoverable_error';
  @override
  Map<String, Object?> get properties => {
    'flow': flow.name,
    'category': category.name,
  };

  /// The ONLY place a [RecoverableErrorEvent] is ever constructed. Returns
  /// `null` — meaning "do not emit anything" — for every outcome outside
  /// the narrow infrastructure-failure allowlist above (unauthorized,
  /// forbidden, not-found, validation, cancellation, and any non-`ApiException`
  /// failure, which belongs in crash/error reporting instead — see the
  /// class doc comment). Callers must treat a `null` result as "nothing to
  /// capture", never substitute a fallback category.
  static RecoverableErrorEvent? forFlow(
    RecoverableErrorFlow flow,
    Object error,
  ) {
    if (error is! ApiException) return null;
    if (error.isCancelled) return null;
    if (error.isTimeout) {
      return RecoverableErrorEvent(flow, RecoverableErrorCategory.timeout);
    }
    if (error.isConnectionError) {
      return RecoverableErrorEvent(
        flow,
        RecoverableErrorCategory.offlineOrConnection,
      );
    }
    if (error.statusCode != null && error.statusCode! >= 500) {
      return RecoverableErrorEvent(flow, RecoverableErrorCategory.server);
    }
    // unauthorized / forbidden / not-found / validation / anything else:
    // expected, already-handled outcomes — never a reliability signal.
    return null;
  }
}

// --- Availability (SPEC-029A) ----------------------------------------------
//
// Permission lifecycle only — never the derived busy/free/unknown value,
// never exact times, never event counts, never a calendar/provider/account
// name. See `AvailabilityController`, the only caller of all four events
// below.

/// Fired right before the OS permission dialog is shown — i.e. immediately
/// after the user taps "Connect calendar" in Profile, following the
/// value-explanation copy (see `AvailabilityController.connect`). Never
/// fired from onboarding, app startup, or any background/retry path.
final class AvailabilityPermissionPrompted extends AnalyticsEvent {
  const AvailabilityPermissionPrompted();
  @override
  String get name => 'availability_permission_prompted';
}

final class AvailabilityPermissionGranted extends AnalyticsEvent {
  const AvailabilityPermissionGranted();
  @override
  String get name => 'availability_permission_granted';
}

final class AvailabilityPermissionDenied extends AnalyticsEvent {
  const AvailabilityPermissionDenied();
  @override
  String get name => 'availability_permission_denied';
}

/// Fired when the user explicitly disables POLAWARE's own calendar usage
/// (see `AvailabilityController.disconnect`) — never implies the OS-level
/// grant was revoked.
final class AvailabilityDisconnected extends AnalyticsEvent {
  const AvailabilityDisconnected();
  @override
  String get name => 'availability_disconnected';
}

// --- Voice command latency (stage timing, no content) -----------------------

/// Which resolution path produced the command's meaning. Closed vocabulary.
enum VoiceResolutionPath { cache, deterministic, ai, none }

/// How a voice command ended. Closed vocabulary.
enum VoiceCommandOutcome {
  applied,
  needsConfirmation,
  needsResolution,
  unavailable,
  failed,
  cancelled,
}

/// Fired once per submitted voice command with the measured wall time of each
/// pipeline stage in whole milliseconds. It never carries the transcript, the
/// audio, item names or amounts - only closed enums and integers.
final class VoiceCommandTimed extends AnalyticsEvent {
  const VoiceCommandTimed({
    required this.path,
    required this.outcome,
    required this.transcribeMs,
    required this.resolveMs,
    required this.executeMs,
    required this.refreshMs,
    required this.totalMs,
  });

  final VoiceResolutionPath path;
  final VoiceCommandOutcome outcome;
  final int transcribeMs;
  final int resolveMs;
  final int executeMs;
  final int refreshMs;
  final int totalMs;

  @override
  String get name => 'voice_command_timed';

  @override
  Map<String, Object?> get properties => {
    'path': path.name,
    'outcome': outcome.name,
    'transcribe_ms': transcribeMs,
    'resolve_ms': resolveMs,
    'execute_ms': executeMs,
    'refresh_ms': refreshMs,
    'total_ms': totalMs,
  };
}

// --- Voice command diagnostics (closed vocabulary, no content) ---------------

/// WHERE in the voice pipeline a command stopped. Closed vocabulary.
enum VoiceFailureCode {
  unsupportedPlatform('unsupported_platform'),
  permissionDenied('permission_denied'),
  recorderInitFailed('recorder_init_failed'),
  audioSessionFailed('audio_session_failed'),
  emptyRecording('empty_recording'),
  uploadFailed('upload_failed'),
  timeout('timeout'),
  transcriptionBackendFailed('transcription_backend_failed'),
  aiParseFailed('ai_parse_failed'),
  persistenceFailed('persistence_failed');

  const VoiceFailureCode(this.wire);
  final String wire;
}

/// The backend error codes a voice diagnostic may repeat. Anything else is
/// reported as `other`, so a free-text value can never reach analytics.
const Set<String> kVoiceBackendErrorCodes = {
  'ai_disabled',
  'ai_timeout',
  'ai_provider_auth',
  'ai_model_unavailable',
  'ai_audio_rejected',
  'ai_provider_rate_limited',
  'ai_provider_unreachable',
  'ai_provider_error',
  'ai_busy',
  'ai_debounced',
  'ai_rate_limited',
};

/// Fired once when a voice command fails, with the stage that failed. It never
/// carries audio, the transcript, an item name or an exception message - only
/// a closed failure code, an allow-listed backend error code and (when there
/// was one) the HTTP status.
final class VoiceCommandFailed extends AnalyticsEvent {
  const VoiceCommandFailed({
    required this.code,
    this.backendCode,
    this.httpStatus,
  });

  final VoiceFailureCode code;
  final String? backendCode;
  final int? httpStatus;

  @override
  String get name => 'voice_command_failed';

  @override
  Map<String, Object?> get properties => {
    'code': code.wire,
    if (backendCode != null)
      'backend_code':
          kVoiceBackendErrorCodes.contains(backendCode) ? backendCode : 'other',
    if (httpStatus != null) 'http_status': httpStatus,
  };
}

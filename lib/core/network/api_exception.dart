/// A clean, UI-consumable error raised by the network layer.
///
/// Every failure from Dio is normalized into one of these, so widgets never
/// need to know about `DioException`, socket errors or raw response maps.
class ApiException implements Exception {
  const ApiException({
    required this.message,
    this.statusCode,
    this.isConnectionError = false,
    this.isTimeout = false,
    this.isCancelled = false,
    this.detail,
  });

  /// Human-readable message, safe to render in the UI.
  final String message;

  /// HTTP status code, if the server responded at all.
  final int? statusCode;

  /// True when the backend was unreachable (timeout, refused, no network).
  /// Always true when [isTimeout] is — see that field for the finer-grained
  /// distinction a caller doing SPEC-028 reliability classification needs.
  final bool isConnectionError;

  /// True specifically for a connect/send/receive/transform TIMEOUT, as
  /// opposed to a refused/unreachable connection with no timeout involved.
  /// [isConnectionError] is also true in this case — this field only adds a
  /// finer distinction on top, it never contradicts it. Added for SPEC-028
  /// so `RecoverableErrorEvent`'s `timeout` vs `offline_or_connection`
  /// categories reflect a real, deliberately-classified fact rather than a
  /// guess.
  final bool isTimeout;

  /// True when *we* aborted the request via a `CancelToken` — the user left
  /// the screen or tapped "Abbrechen".
  ///
  /// SPEC-007: a cancellation is not a failure and must never surface as a
  /// red error card. Distinguishing it here keeps that decision out of every
  /// individual controller.
  final bool isCancelled;

  /// FastAPI's `detail` payload when it was a JSON object rather than a
  /// plain string.
  ///
  /// The AI gateway answers `{"detail": {"code", "message", "retry_after",
  /// "request_id"}}`. Keeping the structured form lets callers branch on a
  /// stable machine code instead of pattern-matching German prose — see
  /// `AiError.fromApiException`.
  final Map<String, dynamic>? detail;

  bool get isNotFound => statusCode == 404;

  /// SPEC-005: the row exists but belongs to another household member and is
  /// tagged `private`. Distinct from [isNotFound] — the UI should say
  /// "gehört jemand anderem", not "gibt es nicht".
  bool get isForbidden => statusCode == 403;

  bool get isValidationError => statusCode == 400 || statusCode == 422;

  /// SPEC-007: 409 means an AI request for this workspace is already in
  /// flight; 429 means a budget guard rejected this one.
  bool get isConflict => statusCode == 409;
  bool get isRateLimited => statusCode == 429;

  /// The gateway's machine-readable reason, when there is one.
  String? get errorCode => detail?['code'] as String?;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

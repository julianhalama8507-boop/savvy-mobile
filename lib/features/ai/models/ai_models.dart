import '../../../core/network/api_exception.dart';

/// Models for the AI Gateway (SPEC-007).
///
/// ## No credentials live here — by construction
///
/// There is no API key field, no provider SDK and no base URL for OpenAI in
/// this file or anywhere else in `lib/`. The client knows exactly one AI
/// address: Savvy's own `/api/v1/ai/...`. Everything that costs money is
/// decided server-side, so a decompiled APK yields nothing an attacker can
/// spend.

/// One reply from `POST /ai/{ws}/chat`.
class AiChatReply {
  const AiChatReply({
    required this.reply,
    required this.provider,
    required this.requestId,
    this.model,
    this.degraded = false,
    this.errorCode,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
  });

  /// The answer text. Always non-empty — when the LLM is unavailable this
  /// carries the backend's deterministic fallback instead.
  final String reply;

  /// `'openai'` when the LLM answered, `'local'` for the deterministic
  /// fallback. Rendered in the UI so the user is never told a database
  /// query was intelligence.
  final String provider;

  /// Correlates this answer with the backend logs. Worth showing in a
  /// support/debug surface — it is the only handle on a failed request.
  final String requestId;

  final String? model;

  /// True when an LLM *was* configured but unusable, and [reply] is the
  /// fallback. [errorCode] says why (`ai_timeout`, `ai_auth`, ...).
  final bool degraded;
  final String? errorCode;

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;

  bool get isFromLlm => provider == 'openai';

  factory AiChatReply.fromJson(Map<String, dynamic> json) {
    final usage = json['usage'];
    final tokens = usage is Map<String, dynamic> ? usage : const {};
    return AiChatReply(
      reply: json['reply'] as String? ?? '',
      provider: json['provider'] as String? ?? 'local',
      requestId: json['request_id'] as String? ?? '',
      model: json['model'] as String?,
      degraded: json['degraded'] as bool? ?? false,
      errorCode: json['error_code'] as String?,
      promptTokens: (tokens['prompt_tokens'] as num?)?.toInt() ?? 0,
      completionTokens: (tokens['completion_tokens'] as num?)?.toInt() ?? 0,
      totalTokens: (tokens['total_tokens'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Why an AI request failed, in a form the UI can branch on.
///
/// Mirrors `savvy/ai/errors.py`. Branching on [code] rather than on the
/// message means a reworded German string never breaks retry behaviour.
enum AiErrorKind {
  /// Another AI request is still running (HTTP 409). Waiting fixes it;
  /// retrying immediately does not.
  busy,

  /// The exact same prompt is already in flight — a double submit (409).
  duplicate,

  /// Requests came too fast (429). [AiError.retryAfter] says how long.
  debounced,

  /// Per-minute or per-day quota exhausted (429).
  rateLimited,

  /// The user cancelled, or the screen closed.
  cancelled,

  /// Backend unreachable — no network, server down.
  offline,

  /// Anything else.
  unknown;

  /// Whether offering a retry button makes sense at all.
  ///
  /// [duplicate] and [busy] are deliberately excluded: a retry there would
  /// just collide with the request that is already running.
  bool get isRetryable => switch (this) {
        AiErrorKind.debounced => true,
        AiErrorKind.rateLimited => true,
        AiErrorKind.offline => true,
        AiErrorKind.unknown => true,
        AiErrorKind.busy => false,
        AiErrorKind.duplicate => false,
        AiErrorKind.cancelled => false,
      };
}

class AiError implements Exception {
  const AiError({
    required this.kind,
    required this.message,
    this.retryAfter,
    this.requestId,
  });

  final AiErrorKind kind;

  /// Human-readable, safe to render. Comes from the backend when it sent
  /// one, otherwise a local default.
  final String message;

  /// How long to wait before retrying, when the backend told us.
  final Duration? retryAfter;

  final String? requestId;

  bool get isRetryable => kind.isRetryable;

  @override
  String toString() => 'AiError(${kind.name}): $message';

  /// Maps a transport-level [ApiException] onto a typed AI error.
  ///
  /// The backend answers `{"detail": {"code", "message", "retry_after"}}`;
  /// [ApiException] has already flattened `detail` to its message when it
  /// was a plain string, so [detail] is passed separately when structured.
  factory AiError.fromApiException(ApiException e,
      [Map<String, dynamic>? detail]) {
    if (e.isCancelled) {
      return const AiError(
        kind: AiErrorKind.cancelled,
        message: 'Anfrage abgebrochen.',
      );
    }
    if (e.isConnectionError) {
      return AiError(kind: AiErrorKind.offline, message: e.message);
    }

    final code = detail?['code'] as String?;
    final retryAfterSeconds = (detail?['retry_after'] as num?)?.toDouble();
    final serverMessage = detail?['message'] as String?;

    final kind = switch (code) {
      'ai_busy' => AiErrorKind.busy,
      'ai_duplicate' => AiErrorKind.duplicate,
      'ai_debounced' => AiErrorKind.debounced,
      'ai_rate_limited' => AiErrorKind.rateLimited,
      _ => AiErrorKind.unknown,
    };

    return AiError(
      kind: kind,
      message: serverMessage ?? e.message,
      retryAfter: retryAfterSeconds == null
          ? null
          : Duration(milliseconds: (retryAfterSeconds * 1000).round()),
      requestId: detail?['request_id'] as String?,
    );
  }
}

/// Response of `GET /ai/{ws}/status` — contains no key material.
class AiStatus {
  const AiStatus({
    required this.enabled,
    this.model,
    this.usedLastMinute = 0,
    this.usedToday = 0,
    this.perMinute = 0,
    this.perDay = 0,
  });

  /// Whether the backend has an API key configured. The UI uses this to
  /// decide whether an AI affordance is worth showing at all.
  final bool enabled;
  final String? model;

  final int usedLastMinute;
  final int usedToday;
  final int perMinute;
  final int perDay;

  int get remainingToday => (perDay - usedToday).clamp(0, perDay);

  /// Parses the ACTIVE, FLAT `GET /ai/{ws}/status` response
  /// (`savvy/domain/ai/schemas.py::AiStatusOut`): `enabled`, `model`,
  /// `used_last_minute`, `used_today`, `per_minute` and `per_day` all live
  /// at the top level — there is no nested `limits`/`usage` object.
  ///
  /// SPEC-021A: `enabled`, `used_last_minute`, `used_today`, `per_minute`
  /// and `per_day` are all required by the real contract. A malformed 200
  /// response missing one of them throws rather than silently reporting
  /// fake zero usage — "unknown" must never be presented as "used: 0".
  factory AiStatus.fromJson(Map<String, dynamic> json) {
    final enabled = json['enabled'];
    final usedLastMinute = json['used_last_minute'];
    final usedToday = json['used_today'];
    final perMinute = json['per_minute'];
    final perDay = json['per_day'];
    if (enabled is! bool ||
        usedLastMinute is! num ||
        usedToday is! num ||
        perMinute is! num ||
        perDay is! num) {
      throw const FormatException(
          'AiStatus: malformed /status response — a required field was '
          'missing or had the wrong type.');
    }
    return AiStatus(
      enabled: enabled,
      model: json['model'] as String?,
      usedLastMinute: usedLastMinute.toInt(),
      usedToday: usedToday.toInt(),
      perMinute: perMinute.toInt(),
      perDay: perDay.toInt(),
    );
  }
}

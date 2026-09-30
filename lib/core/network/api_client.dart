import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';

import '../../features/auth/state/session_controller.dart';
import '../config/app_config.dart';
import 'api_exception.dart';

/// Robust HTTP client wrapping [Dio] for the Savvy FastAPI backend.
///
/// Responsibilities:
///  * base-URL configuration (see [AppConfig.apiBaseUrl]),
///  * JSON defaults and sane timeouts,
///  * attaching a real `Authorization: Bearer <token>` header to every
///    request that has one available (the backend derives identity from a
///    verified JWT — see `savvy/auth/deps.py::get_current_user` — never
///    from a request parameter),
///  * surfacing a 401 to [onUnauthorized] so the session layer can react
///    (attempt a silent refresh, or sign the user out) instead of the
///    error just dead-ending in the UI,
///  * an interceptor that maps transport + HTTP errors (400/403/404/422/5xx)
///    into clean [ApiException]s for the UI layer.
///
/// This client carries **no third-party credentials**. Third-party APIs are
/// called by the backend, never from here (SPEC-005, Goal 5). The bearer
/// token it does carry is the user's own session token, supplied by
/// [getAccessToken].
class ApiClient {
  ApiClient({
    Dio? dio,
    this.getAccessToken,
    this.onUnauthorized,
  }) : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = AppConfig.apiBaseUrl
      ..connectTimeout = AppConfig.connectTimeout
      ..receiveTimeout = AppConfig.receiveTimeout
      ..headers = {'Accept': 'application/json'}
      ..responseType = ResponseType.json;

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
          // A caller-supplied Authorization header (used once, during
          // session bootstrap, before SessionController's state holds the
          // fresh token yet) always wins over the ambient session token.
          if (!options.headers.containsKey('Authorization')) {
            final token = getAccessToken?.call();
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
        onError: (DioException error, ErrorInterceptorHandler handler) {
          if (error.response?.statusCode == 401) {
            onUnauthorized?.call();
          }
          handler.reject(
            error.copyWith(error: _mapDioError(error)),
          );
        },
      ),
    );

    if (kDebugMode) {
      // POL-57 Phase 5 security fix: `LogInterceptor`'s `requestHeader`/
      // `responseHeader` default to `true` — the previous configuration
      // here only disabled `requestBody`/`responseBody`, so every
      // request's headers, including `Authorization: Bearer <token>`,
      // were still printed to the console in every debug build. Confirmed
      // on a physical Android device. Every header is disabled here, not
      // just `Authorization` specifically — this client also carries
      // cookies on some platforms and an `Idempotency-Key` header (see
      // `FinanceRepository.createExpense`), neither of which belongs in a
      // console log either. `request`/`requestUrl`/`responseUrl`/`error`
      // stay at their defaults so the endpoint, method and status of
      // every call remains visible for debugging — none of those carry
      // any credential or secret.
      _dio.interceptors.add(
        LogInterceptor(
          requestHeader: false,
          responseHeader: false,
          requestBody: false,
          responseBody: false,
        ),
      );
    }
  }

  final Dio _dio;

  /// Returns the current session's access token, or null if there isn't
  /// one. Read fresh on every request rather than captured once, so a
  /// token refresh takes effect on the very next call.
  final String? Function()? getAccessToken;

  /// Fired (fire-and-forget) whenever the backend answers 401. The session
  /// layer wires this to attempt a refresh and, failing that, sign out —
  /// this client itself has no opinion on session lifecycle.
  final void Function()? onUnauthorized;

  /// GET returning a JSON object.
  ///
  /// [cancelToken] (SPEC-007) lets a caller abort an in-flight request when
  /// the user leaves the screen. Optional and defaulted, so every existing
  /// call site is unaffected.
  Future<Map<String, dynamic>> getObject(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Map<String, String>? headers,
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.get<Map<String, dynamic>>(
        path,
        queryParameters: query,
        cancelToken: cancelToken,
        options: headers != null ? Options(headers: headers) : null,
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// GET returning a JSON array.
  ///
  /// [cancelToken] (SPEC-015C) lets a caller abort a superseded request —
  /// used by the food-search debounce so a slower earlier response can
  /// never overwrite a newer one.
  Future<List<dynamic>> getList(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Map<String, String>? headers,
  }) async {
    final response = await _request<List<dynamic>>(
      () => _dio.get<List<dynamic>>(
        path,
        queryParameters: query,
        cancelToken: cancelToken,
        options: headers != null ? Options(headers: headers) : null,
      ),
    );
    return response ?? const <dynamic>[];
  }

  /// POST returning a JSON object.
  ///
  /// [cancelToken] (SPEC-007) aborts the request in flight. An AI call that
  /// nobody is waiting for any more is money on fire, so the AI repository
  /// always passes one.
  Future<Map<String, dynamic>> postObject(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Map<String, String>? headers,
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        queryParameters: query,
        cancelToken: cancelToken,
        options: headers != null ? Options(headers: headers) : null,
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// POST a single binary file as `multipart/form-data`, returning a JSON
  /// object. SPEC-024: used for receipt-photo upload — the field name is
  /// always `file`, matching the backend's `UploadFile = File(...)`
  /// parameter (`savvy/domain/ai/router.py::extract_receipt_draft`).
  Future<Map<String, dynamic>> postMultipartFile(
    String path, {
    required List<int> bytes,
    required String filename,
    required String contentType,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(
        bytes,
        filename: filename,
        contentType: MediaType.parse(contentType),
      ),
    });
    final response = await _request<Map<String, dynamic>>(
      () => _dio.post<Map<String, dynamic>>(
        path,
        data: formData,
        cancelToken: cancelToken,
        // A per-call budget for slow uploads (e.g. receipt vision
        // extraction); everything else keeps the app-wide timeout.
        options: receiveTimeout == null
            ? null
            : Options(receiveTimeout: receiveTimeout),
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// PATCH returning a JSON object.
  Future<Map<String, dynamic>> patchObject(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.patch<Map<String, dynamic>>(
        path,
        data: body,
        queryParameters: query,
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// PUT returning a JSON object.
  ///
  /// Added for the canonical, full-replace-upsert profile endpoints
  /// (`PUT /users/me/body-profile`, `PUT /users/me/dietary-profile` — see
  /// `savvy/domain/profile/router.py`). No caller needed this verb before
  /// this client had no way to reach either endpoint.
  Future<Map<String, dynamic>> putObject(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.put<Map<String, dynamic>>(
        path,
        data: body,
        queryParameters: query,
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// DELETE.
  ///
  /// Added in SPEC-005: the shopping list has shipped a `DELETE` endpoint
  /// since SPEC-001 and the fridge gained one now, but this layer had no
  /// verb for it — which is why "Eintrag löschen" was missing from the UI.
  /// The backend answers 204 (no content) for both, so the return type is
  /// deliberately `void`.
  Future<void> delete(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    await _request<dynamic>(
      () => _dio.delete<dynamic>(path, data: body, queryParameters: query),
    );
  }

  Future<T?> _request<T>(Future<Response<T>> Function() send) async {
    try {
      final response = await send();
      return response.data;
    } on DioException catch (e) {
      final mapped = e.error;
      if (mapped is ApiException) throw mapped;
      throw _mapDioError(e);
    }
  }

  /// Maps every Dio failure mode to a single, clean [ApiException].
  ///
  /// SPEC-028 hardening: this chokepoint CLASSIFIES (sets [ApiException.
  /// isConnectionError]/[ApiException.isTimeout]/`statusCode`, the honest,
  /// reusable technical facts every caller already needed) but never itself
  /// emits analytics — classification is not the same thing as a product
  /// reliability signal. `ApiClient` is shared by every feature, including
  /// background/cross-domain sync calls whose failure is not a meaningful
  /// user-facing event; deciding THAT is a per-flow judgment call, made at
  /// specific controller boundaries via `RecoverableErrorEvent.forFlow`
  /// (see `SessionController`/`TodayController`/`OnboardingFlowController`/
  /// `HouseholdScreen`), never here.
  static ApiException _mapDioError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiException(
          message: 'Der POLAWARE-Server antwortet nicht (Timeout).',
          isConnectionError: true,
          isTimeout: true,
        );
      case DioExceptionType.connectionError:
        return const ApiException(
          message: 'Keine Verbindung zum POLAWARE-Backend möglich.',
          isConnectionError: true,
        );
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        return ApiException(
          statusCode: status,
          message: _detailFromResponse(error.response, status),
          // SPEC-007: the AI gateway returns a structured detail object
          // ({code, message, retry_after}). Flattening it to a string would
          // force callers to parse German prose to decide whether a retry is
          // even allowed, so the object is carried through intact.
          detail: _structuredDetail(error.response),
        );
      case DioExceptionType.cancel:
        // SPEC-007: we aborted this on purpose. Flagged so the UI can stay
        // silent instead of showing an error the user just caused.
        return const ApiException(
          message: 'Anfrage abgebrochen.',
          isCancelled: true,
        );
      case DioExceptionType.badCertificate:
      case DioExceptionType.unknown:
        return const ApiException(
          message: 'Unerwarteter Netzwerkfehler.',
          isConnectionError: true,
        );
    }
  }

  /// Returns FastAPI's `detail` when it is a JSON object, else null.
  static Map<String, dynamic>? _structuredDetail(Response<dynamic>? response) {
    final data = response?.data;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is Map<String, dynamic>) return detail;
    }
    return null;
  }

  /// Extracts FastAPI's `detail` payload into a readable string.
  static String _detailFromResponse(Response<dynamic>? response, int? status) {
    final data = response?.data;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      // SPEC-007 gateway errors: {"detail": {"code", "message", ...}}
      if (detail is Map<String, dynamic>) {
        final message = detail['message'];
        if (message is String && message.isNotEmpty) return message;
      }
      if (detail is List && detail.isNotEmpty) {
        // Pydantic 422 validation errors: [{loc, msg, type}, ...]
        final first = detail.first;
        if (first is Map<String, dynamic> && first['msg'] is String) {
          return first['msg'] as String;
        }
      }
    }
    return switch (status) {
      400 => 'Ungültige Anfrage.',
      403 => 'Das gehört einem anderen Mitbewohner.',
      404 => 'Nicht gefunden.',
      422 => 'Eingabe konnte nicht verarbeitet werden.',
      _ => 'Serverfehler ($status).',
    };
  }
}

/// App-wide singleton [ApiClient], wired to the session layer.
///
/// `ref.read` (not `watch`) is used inside the closures deliberately: they
/// only need to be evaluated at request time, and reading the *current*
/// session token/refresh-notifier per request is exactly right — rebuilding
/// this whole client (and its Dio instance) every time the access token
/// rotates would be wasteful and is unnecessary, since [getAccessToken] is
/// re-invoked fresh on every outgoing request.
final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    getAccessToken: () =>
        ref.read(sessionControllerProvider).valueOrNull?.accessToken,
    onUnauthorized: () =>
        ref.read(sessionControllerProvider.notifier).handleUnauthorized(),
  );
});

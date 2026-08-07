import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import 'api_exception.dart';

/// Robust HTTP client wrapping [Dio] for the Savvy FastAPI backend.
///
/// Responsibilities:
///  * base-URL configuration (see [AppConfig.apiBaseUrl]),
///  * JSON defaults and sane timeouts,
///  * attaching the acting user to every request (SPEC-005 — the backend
///    derives item ownership and visibility from `?user_id=`),
///  * an interceptor that maps transport + HTTP errors (400/403/404/422/5xx)
///    into clean [ApiException]s for the UI layer.
///
/// This client carries **no credentials**. Third-party APIs are called by the
/// backend, never from here (SPEC-005, Goal 5).
class ApiClient {
  ApiClient({Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = AppConfig.apiBaseUrl
      ..connectTimeout = AppConfig.connectTimeout
      ..receiveTimeout = AppConfig.receiveTimeout
      ..headers = {'Accept': 'application/json'}
      ..responseType = ResponseType.json;

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
          // Attribution, not authentication: the backend needs to know which
          // household member is acting so it can set `owner_id` and hide
          // other members' private items. An explicit per-call `user_id`
          // (e.g. viewing another member's shelf) always wins.
          options.queryParameters.putIfAbsent(
            'user_id',
            () => AppConfig.currentUserId,
          );
          handler.next(options);
        },
        onError: (DioException error, ErrorInterceptorHandler handler) {
          handler.reject(
            error.copyWith(error: _mapDioError(error)),
          );
        },
      ),
    );

    if (kDebugMode) {
      _dio.interceptors.add(
        LogInterceptor(requestBody: false, responseBody: false),
      );
    }
  }

  final Dio _dio;

  /// GET returning a JSON object.
  ///
  /// [cancelToken] (SPEC-007) lets a caller abort an in-flight request when
  /// the user leaves the screen. Optional and defaulted, so every existing
  /// call site is unaffected.
  Future<Map<String, dynamic>> getObject(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.get<Map<String, dynamic>>(
        path,
        queryParameters: query,
        cancelToken: cancelToken,
      ),
    );
    return response ?? const <String, dynamic>{};
  }

  /// GET returning a JSON array.
  Future<List<dynamic>> getList(
    String path, {
    Map<String, dynamic>? query,
  }) async {
    final response = await _request<List<dynamic>>(
      () => _dio.get<List<dynamic>>(path, queryParameters: query),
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
  }) async {
    final response = await _request<Map<String, dynamic>>(
      () => _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        queryParameters: query,
        cancelToken: cancelToken,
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
  static ApiException _mapDioError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiException(
          message: 'Der Savvy-Server antwortet nicht (Timeout).',
          isConnectionError: true,
        );
      case DioExceptionType.connectionError:
        return const ApiException(
          message: 'Keine Verbindung zum Savvy-Backend möglich.',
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

/// App-wide singleton [ApiClient].
final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

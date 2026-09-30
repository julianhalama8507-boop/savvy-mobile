import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/config/app_config.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/features/purchases/data/purchases_repository.dart';

/// Regression: a real receipt-vision extraction takes >10 s (11.6 s measured
/// for a small clean receipt; more for a phone photo). The app-wide 12 s
/// receive timeout — and the backend's shared 8 s provider timeout — made
/// receipt scanning fail. The upload now carries its own, longer budget.
class _CapturingAdapter implements HttpClientAdapter {
  final List<RequestOptions> seen = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(options);
    return ResponseBody.fromBytes(
      utf8.encode(
        jsonEncode({
          'lines': <dynamic>[],
          'merchant': null,
          'occurred_at_hint': null,
          'status': 'ok',
          'provider': 'openai',
          'degraded': false,
          'error_code': null,
          'model': 'm',
          'request_id': 'r',
        }),
      ),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  ApiClient clientWith(_CapturingAdapter adapter) => ApiClient(
    dio:
        Dio(BaseOptions(receiveTimeout: AppConfig.receiveTimeout))
          ..httpClientAdapter = adapter,
  );

  test('postMultipartFile keeps the app-wide receive timeout by default', () async {
    final adapter = _CapturingAdapter();
    await clientWith(adapter).postMultipartFile(
      '/x',
      bytes: [1, 2, 3],
      filename: 'a.jpg',
      contentType: 'image/jpeg',
    );
    expect(adapter.seen.single.receiveTimeout, AppConfig.receiveTimeout);
  });

  test('postMultipartFile honours a per-call receive timeout', () async {
    final adapter = _CapturingAdapter();
    await clientWith(adapter).postMultipartFile(
      '/x',
      bytes: [1, 2, 3],
      filename: 'a.jpg',
      contentType: 'image/jpeg',
      receiveTimeout: const Duration(seconds: 45),
    );
    expect(adapter.seen.single.receiveTimeout, const Duration(seconds: 45));
  });

  test('receipt extraction uploads with the long vision budget, well above '
      'the 12 s default', () async {
    final adapter = _CapturingAdapter();
    final repo = PurchasesRepository(clientWith(adapter));
    await repo.extractReceiptDraft(
      'ws',
      bytes: [1, 2, 3],
      filename: 'r.jpg',
      contentType: 'image/jpeg',
    );
    final timeout = adapter.seen.single.receiveTimeout!;
    expect(timeout, receiptExtractionReceiveTimeout);
    expect(timeout, greaterThan(AppConfig.receiveTimeout));
    expect(timeout.inSeconds, greaterThanOrEqualTo(35));
  });
}

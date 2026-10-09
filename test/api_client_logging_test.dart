import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';

/// A minimal [HttpClientAdapter] that never touches the network — returns
/// a canned 200 JSON response immediately. Used only so [ApiClient]'s real
/// debug-mode logging interceptor runs against a genuine request/response
/// round trip, without depending on network access in this test
/// environment.
class _FakeAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      utf8.encode(jsonEncode({'ok': true})),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// POL-57 Phase 5 — regression coverage for the credential-log fix.
///
/// A real Samsung Android debug log leaked the full bearer JWT because
/// `LogInterceptor`'s `requestHeader`/`responseHeader` default to `true` —
/// the previous configuration only disabled `requestBody`/`responseBody`.
/// This test exercises the REAL, unmodified `ApiClient` (only its
/// `HttpClientAdapter` is swapped for [_FakeAdapter], so no actual network
/// call happens) through a genuine request/response round trip, captures
/// every line Dio's `LogInterceptor` actually emits, and asserts a
/// sentinel standing in for a real token never appears anywhere in that
/// captured output. A real token is never used in this test, per the
/// security review's own instruction.
///
/// Dio's `LogInterceptor` default sink (`_debugPrint` inside the `dio`
/// package) calls plain `print()` inside an `assert()` block — it does
/// NOT go through Flutter's `debugPrint`, despite that name appearing in
/// the class's own doc comment as merely a suggested override. Capturing
/// it correctly therefore requires a zone-level `print` override
/// ([runZoned]'s `ZoneSpecification.print`), not a `debugPrint` override —
/// using the latter would silently capture nothing and make this test
/// pass vacuously regardless of whether the fix actually works.
void main() {
  const sentinelToken = 'SECRET_TOKEN_MUST_NOT_BE_LOGGED';

  test('debug-mode request logging never prints Authorization, or any request/'
      'response header, including the bearer token', () async {
    final dio = Dio()..httpClientAdapter = _FakeAdapter();
    final captured = <String>[];

    await runZoned(
      () async {
        final client = ApiClient(dio: dio, getAccessToken: () => sentinelToken);
        await client.getObject('/ping');
        await client.postObject('/ping', body: {'irrelevant': 'body'});
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => captured.add(line),
      ),
    );

    final joined = captured.join('\n');
    expect(
      joined.contains(sentinelToken),
      isFalse,
      reason:
          'the bearer token must never appear anywhere in debug console '
          'output',
    );
    expect(
      joined.contains('Authorization'),
      isFalse,
      reason:
          'no header name should be logged at all — requestHeader/'
          'responseHeader must both be disabled, not just the body',
    );
    // A genuinely useful signal (endpoint/method/status) should still be
    // visible — this fix must not have silenced logging entirely.
    expect(
      joined.contains('/ping'),
      isTrue,
      reason:
          'request/response visibility for debugging must be preserved; '
          'only headers and bodies are disabled',
    );
  });
}

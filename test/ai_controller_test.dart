import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/ai/data/ai_repository.dart';
import 'package:savvy/features/ai/models/ai_models.dart';
import 'package:savvy/features/ai/state/ai_controller.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_session_controller.dart';

/// SPEC-007 — client-side AI guards.
///
/// No network: a fake [AiRepository] is injected through the provider
/// override, so these tests assert *how often and whether* a request is made
/// — which is the whole point of budget protection.

class FakeAiRepository implements AiRepository {
  FakeAiRepository({this.delay = Duration.zero, this.failWith});

  int callCount = 0;
  final List<String> messages = [];
  final Duration delay;
  AiError? failWith;

  /// Completes manually when set — lets a test hold a request "in flight".
  Completer<void>? gate;

  @override
  Future<AiChatReply> chat(
    String workspaceId,
    String message, {
    CancelToken? cancelToken,
  }) async {
    callCount++;
    messages.add(message);
    if (gate != null) await gate!.future;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (cancelToken?.isCancelled ?? false) {
      throw const AiError(
        kind: AiErrorKind.cancelled,
        message: 'Anfrage abgebrochen.',
      );
    }
    final error = failWith;
    if (error != null) throw error;
    return AiChatReply(
      reply: 'Antwort auf: $message',
      provider: 'openai',
      requestId: 'req-$callCount',
      model: 'gpt-test',
    );
  }

  @override
  Future<AiStatus> fetchStatus(
    String workspaceId, {
    CancelToken? cancelToken,
  }) async => const AiStatus(enabled: true, model: 'gpt-test', perDay: 200);
}

Future<ProviderContainer> makeContainer(FakeAiRepository repo) async {
  final container = ProviderContainer(
    overrides: [
      aiRepositoryProvider.overrideWithValue(repo),
      fakeSessionOverride,
    ],
  );
  addTearDown(container.dispose);
  // See the identical comment in calories_controller_test.dart's
  // makeContainer: AsyncNotifier.build() always completes via a microtask,
  // so any test that reads a controller depending on
  // activeWorkspaceIdProvider immediately after container construction
  // must wait for the fake session first.
  await container.read(sessionControllerProvider.future);

  // P1-C root-cause fix (test harness only — see the diagnosis in the P1-C
  // report): `aiControllerProvider` is `AutoDispose` by deliberate product
  // design (a real widget's `ref.watch` keeps it alive for exactly as long
  // as the screen is mounted, cancelling any in-flight paid request on
  // dispose). A bare `container.read(...)` establishes no such listener, so
  // once a test `await`s across an event-loop turn (e.g.
  // `Future<void>.delayed(Duration.zero)`) with nothing keeping the
  // provider alive, Riverpod is free to dispose and silently recreate it —
  // the next read then sees a fresh `AiState()` instead of the mutated one,
  // which is exactly what made two tests in this file flaky/failing:
  // "single-flight guard" and "a failure sets an error state". A retained
  // `container.listen` subscription — closed deterministically here in
  // `tearDown`, mirroring what a real widget's `ref.watch` does for the
  // lifetime of the screen — reproduces that real keep-alive without
  // changing `AiController` itself in any way.
  final subscription = container.listen(aiControllerProvider, (_, __) {});
  addTearDown(subscription.close);

  return container;
}

void main() {
  group('AiController — no automatic spending', () {
    test('build() performs no request', () async {
      final repo = FakeAiRepository();
      final container = await makeContainer(repo);

      final state = container.read(aiControllerProvider);

      expect(state.phase, AiPhase.idle);
      expect(repo.callCount, 0, reason: 'reading the provider must not bill');
    });

    test('reading the provider repeatedly never triggers a request', () async {
      final repo = FakeAiRepository();
      final container = await makeContainer(repo);

      for (var i = 0; i < 10; i++) {
        container.read(aiControllerProvider);
      }

      expect(repo.callCount, 0);
    });

    test('empty and whitespace-only messages are never sent', () async {
      final repo = FakeAiRepository();
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      await controller.send('');
      await controller.send('   ');

      expect(repo.callCount, 0);
    });
  });

  group('AiController — single-flight guard', () {
    test('a second send while one is in flight is dropped', () async {
      final repo = FakeAiRepository()..gate = Completer<void>();
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      final first = controller.send('Frage A');
      await Future<void>.delayed(Duration.zero);
      expect(container.read(aiControllerProvider).isLoading, isTrue);

      final second = await controller.send('Frage B');

      expect(second, isNull);
      expect(repo.callCount, 1, reason: 'only one request may be in flight');

      repo.gate!.complete();
      await first;
      expect(container.read(aiControllerProvider).phase, AiPhase.success);
    });
  });

  group('AiController — double-submit guard', () {
    test('a second send immediately after the first is dropped', () async {
      final repo = FakeAiRepository();
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      await controller.send('Frage');
      final second = await controller.send('Noch eine Frage');

      expect(second, isNull);
      expect(repo.callCount, 1);
    });
  });

  group('AiController — cancellation', () {
    test('cancel() returns to idle without an error state', () async {
      final repo = FakeAiRepository()..gate = Completer<void>();
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      final pending = controller.send('Frage');
      await Future<void>.delayed(Duration.zero);
      controller.cancel();

      final state = container.read(aiControllerProvider);
      expect(state.phase, AiPhase.idle);
      expect(
        state.error,
        isNull,
        reason: 'a cancellation the user asked for is not a failure',
      );

      repo.gate!.complete();
      await pending;
    });

    test('disposing the provider cancels the in-flight request', () async {
      final repo = FakeAiRepository()..gate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          aiRepositoryProvider.overrideWithValue(repo),
          fakeSessionOverride,
        ],
      );
      await container.read(sessionControllerProvider.future);
      final controller = container.read(aiControllerProvider.notifier);

      final pending = controller.send('Frage');
      await Future<void>.delayed(Duration.zero);
      container.dispose();

      repo.gate!.complete();
      await pending;
      // The assertion that matters: no state write on a disposed notifier,
      // i.e. no exception escaped.
      expect(repo.callCount, 1);
    });
  });

  group('AiController — failures never retry themselves', () {
    test('a failure sets an error state and sends nothing more', () async {
      final repo = FakeAiRepository(
        failWith: const AiError(
          kind: AiErrorKind.offline,
          message: 'Kein Backend erreichbar.',
        ),
      );
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      await controller.send('Frage');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final state = container.read(aiControllerProvider);
      expect(state.phase, AiPhase.failure);
      expect(state.error!.kind, AiErrorKind.offline);
      expect(repo.callCount, 1, reason: 'no auto-retry, ever');
    });

    test('retry() resends only on explicit call', () async {
      final repo = FakeAiRepository(
        failWith: const AiError(
          kind: AiErrorKind.offline,
          message: 'Kein Backend erreichbar.',
        ),
      );
      final container = await makeContainer(repo);
      final controller = container.read(aiControllerProvider.notifier);

      await controller.send('Frage');
      expect(container.read(aiControllerProvider).canRetry, isTrue);

      repo.failWith = null;
      await controller.retry();

      expect(repo.callCount, 2);
      expect(container.read(aiControllerProvider).phase, AiPhase.success);
    });

    test('busy and duplicate are not offered as retryable', () async {
      for (final kind in [AiErrorKind.busy, AiErrorKind.duplicate]) {
        final repo = FakeAiRepository(
          failWith: AiError(kind: kind, message: 'läuft bereits'),
        );
        final container = await makeContainer(repo);
        final controller = container.read(aiControllerProvider.notifier);

        await controller.send('Frage');

        expect(
          container.read(aiControllerProvider).canRetry,
          isFalse,
          reason: '$kind must not offer a colliding retry',
        );
        expect(await controller.retry(), isNull);
        expect(repo.callCount, 1);
      }
    });
  });

  group('AiError mapping', () {
    ApiException withDetail(int status, Map<String, dynamic> detail) =>
        ApiException(statusCode: status, message: 'ignored', detail: detail);

    test('maps the gateway error codes', () {
      expect(
        AiError.fromApiException(
          withDetail(409, {'code': 'ai_busy', 'message': 'läuft'}),
          {'code': 'ai_busy', 'message': 'läuft'},
        ).kind,
        AiErrorKind.busy,
      );
      expect(
        AiError.fromApiException(withDetail(429, {'code': 'ai_rate_limited'}), {
          'code': 'ai_rate_limited',
        }).kind,
        AiErrorKind.rateLimited,
      );
    });

    test('carries retry_after through as a Duration', () {
      final error = AiError.fromApiException(
        withDetail(429, {'code': 'ai_debounced', 'retry_after': 2.5}),
        {'code': 'ai_debounced', 'retry_after': 2.5},
      );

      expect(error.kind, AiErrorKind.debounced);
      expect(error.retryAfter, const Duration(milliseconds: 2500));
      expect(error.isRetryable, isTrue);
    });

    test('a cancelled request maps to the cancelled kind', () {
      final error = AiError.fromApiException(
        const ApiException(message: 'Anfrage abgebrochen.', isCancelled: true),
      );

      expect(error.kind, AiErrorKind.cancelled);
      expect(error.isRetryable, isFalse);
    });

    test('an unreachable backend maps to offline', () {
      final error = AiError.fromApiException(
        const ApiException(
          message: 'Keine Verbindung.',
          isConnectionError: true,
        ),
      );

      expect(error.kind, AiErrorKind.offline);
      expect(error.isRetryable, isTrue);
    });
  });

  group('AiChatReply parsing', () {
    test('parses a degraded fallback answer', () {
      final reply = AiChatReply.fromJson({
        'reply': 'Verbrauche zuerst den Quark.',
        'provider': 'local',
        'request_id': 'abc123',
        'degraded': true,
        'error_code': 'ai_timeout',
        'model': null,
      });

      expect(reply.isFromLlm, isFalse);
      expect(reply.degraded, isTrue);
      expect(reply.errorCode, 'ai_timeout');
      expect(reply.reply, isNotEmpty);
    });

    test('parses token usage', () {
      final reply = AiChatReply.fromJson({
        'reply': 'ok',
        'provider': 'openai',
        'request_id': 'r1',
        'model': 'gpt-test',
        'usage': {
          'prompt_tokens': 120,
          'completion_tokens': 40,
          'total_tokens': 160,
        },
      });

      expect(reply.isFromLlm, isTrue);
      expect(reply.totalTokens, 160);
    });

    test('tolerates a response with only the SPEC-003 fields', () {
      final reply = AiChatReply.fromJson({
        'reply': 'Hallo',
        'provider': 'local',
      });

      expect(reply.reply, 'Hallo');
      expect(reply.requestId, '');
      expect(reply.degraded, isFalse);
    });
  });

  group('AiStatus.fromJson — flat contract (SPEC-021A)', () {
    test('parses the real, flat /status response', () {
      final status = AiStatus.fromJson({
        'enabled': true,
        'model': 'gpt-4o-mini',
        'used_last_minute': 2,
        'used_today': 7,
        'per_minute': 5,
        'per_day': 50,
      });

      expect(status.enabled, isTrue);
      expect(status.model, 'gpt-4o-mini');
      expect(status.usedLastMinute, 2);
      expect(status.usedToday, 7);
      expect(status.perMinute, 5);
      expect(status.perDay, 50);
    });

    test('does NOT read nested limits/usage objects', () {
      // The shape the backend actually never sends any more (it was the
      // legacy/generic contract's shape) — proves the parser was fixed to
      // the real flat schema rather than merely tolerating both.
      expect(
        () => AiStatus.fromJson({
          'enabled': true,
          'model': 'gpt-4o-mini',
          'limits': {'per_minute': 5, 'per_day': 50},
          'usage': {'used_last_minute': 2, 'used_today': 7},
        }),
        throwsFormatException,
        reason:
            'the required flat fields are absent at the top level, so '
            'this must fail loudly rather than fabricate zero usage',
      );
    });

    test('a malformed response missing required numeric fields fails '
        'loudly instead of silently reporting zero usage', () {
      expect(
        () => AiStatus.fromJson({'enabled': true, 'model': 'gpt-4o-mini'}),
        throwsFormatException,
      );
    });

    test('a malformed response missing "enabled" fails loudly', () {
      expect(
        () => AiStatus.fromJson({
          'used_last_minute': 0,
          'used_today': 0,
          'per_minute': 5,
          'per_day': 50,
        }),
        throwsFormatException,
      );
    });
  });
}

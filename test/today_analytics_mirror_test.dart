import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/fake_analytics.dart';
import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-028: proves the Today Action Lifecycle mirrors are non-authoritative
/// — they fire ONLY after `TodayRepository`'s own call has already
/// succeeded, and a failed backend call never produces a successful mirror
/// (see `TodayController` and `analytics_events.dart`'s
/// `TodayLifecycleMirrorEvent` doc comment).
NextBestAction _action({String fingerprint = 'fp-1'}) => NextBestAction(
      type: NextBestActionType.expiry,
      title: 'irrelevant',
      reason: 'irrelevant',
      reasonFacts: const NextBestActionReasonFacts(count: 1),
      action: const NextBestActionActionPayload(
        destination: NextBestActionDestination.kitchen,
        itemIds: [1],
      ),
      recommendationFingerprint: fingerprint,
    );

class _FakeTodayRepository implements TodayRepository {
  bool failShown = false;
  bool failDismiss = false;

  /// SPEC-028: when set, `fetchToday` throws this instead of the default
  /// `UnimplementedError` — lets a test exercise the
  /// `recoverable_error(flow: today)` boundary with a real `ApiException`.
  Object fetchError = UnimplementedError();

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) =>
      throw fetchError;

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> recordShown(
    String workspaceId,
    NextBestAction action, {
    required String idempotencyKey,
  }) async {
    if (failShown) throw StateError('simulated failure');
    return const TodayActionEventResult(id: 1, eventType: 'shown', exposureId: 'exp-1');
  }

  @override
  Future<TodayActionEventResult> dismiss(
    String workspaceId,
    String exposureId,
    DismissReason reason,
  ) async {
    if (failDismiss) throw StateError('simulated failure');
    return const TodayActionEventResult(id: 1, eventType: 'dismissed', exposureId: 'exp-1');
  }

  @override
  Future<TodayActionEventResult> snooze(String workspaceId, String exposureId, SnoozeWindow window) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) async =>
      const TodayActionEventResult(id: 1, eventType: 'replaced', exposureId: 'exp-1');

  @override
  Future<TodayActionEventResult> sendFeedback(
    String workspaceId,
    String exposureId, {
    required bool positive,
  }) async =>
      TodayActionEventResult(
        id: 1,
        eventType: positive ? 'feedback_positive' : 'feedback_negative',
        exposureId: exposureId,
      );

  @override
  Future<TodayActionAcceptResult> accept(
    String workspaceId,
    String exposureId,
    NextBestAction action,
  ) async =>
      const TodayActionAcceptResult(accepted: true, completed: true);
}

Future<(ProviderContainer, _FakeTodayRepository)> _makeContainer() async {
  final repo = _FakeTodayRepository();
  final container = ProviderContainer(overrides: [
    todayRepositoryProvider.overrideWithValue(repo),
    sessionControllerProvider.overrideWith(FakeSessionController.new),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    apiClientProvider.overrideWithValue(
      ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
    ),
  ]);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  return (container, repo);
}

void main() {
  late FakeAnalytics fake;

  setUp(() => analytics = fake = FakeAnalytics());
  tearDown(() => analytics = const NoOpAnalytics());

  test('recommendation_presented fires only after recordShown succeeds', () async {
    final (container, _) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);

    await controller.recordShownOnce(_action());

    expect(fake.captured, hasLength(1));
    expect(fake.captured.single, isA<RecommendationPresented>());
  });

  test('a failed shown write never emits a successful mirror', () async {
    final (container, repo) = await _makeContainer();
    repo.failShown = true;
    final controller = container.read(todayControllerProvider.notifier);

    await controller.recordShownOnce(_action()); // swallowed by the controller

    expect(fake.captured, isEmpty);
  });

  test('recommendation_dismissed fires only after dismiss succeeds, and a '
      'failed dismiss never emits it', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);

    repo.failDismiss = true;
    await expectLater(
      controller.dismiss(_action(), DismissReason.notNow),
      throwsStateError,
    );
    expect(fake.captured.whereType<RecommendationDismissed>(), isEmpty);

    repo.failDismiss = false;
    await controller.dismiss(_action(fingerprint: 'fp-2'), DismissReason.notNow);
    expect(fake.captured.whereType<RecommendationDismissed>(), hasLength(1));
  });

  test('accept fires recommendation_accepted AND recommendation_completed only '
      'when the backend reports completed == true', () async {
    final (container, _) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);

    await controller.accept(_action());

    expect(fake.captured.whereType<RecommendationAccepted>(), hasLength(1));
    expect(fake.captured.whereType<RecommendationCompleted>(), hasLength(1));
  });

  test('feedback carries only the positive bool and the backend action_type', () async {
    final (container, _) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);

    await controller.sendFeedback(_action(), positive: true);

    final event = fake.captured.whereType<RecommendationFeedback>().single;
    expect(event.properties, {'action_type': 'expiry', 'positive': true});
  });

  group('SPEC-028 hardening: recoverable_error(today) boundary', () {
    test('the initial build() failure (genuine user-initiated screen open) '
        'with a real infrastructure ApiException emits '
        'recoverable_error(flow: today, category: server)', () async {
      final (container, repo) = await _makeContainer();
      repo.fetchError = const ApiException(message: 'x', statusCode: 500);

      await expectLater(
        container.read(todayControllerProvider.future),
        throwsA(isA<ApiException>()),
      );

      final event = fake.captured.whereType<RecoverableErrorEvent>().single;
      expect(event.flow, RecoverableErrorFlow.today);
      expect(event.category, RecoverableErrorCategory.server);
    });

    test('refresh() — shared with background syncAllDomains — never emits '
        'recoverable_error(today), even for the exact same underlying '
        'failure build() already proved it emits for', () async {
      final (container, repo) = await _makeContainer();
      repo.fetchError = const ApiException(message: 'x', statusCode: 500);

      // Let build() run and fail first (its own, separately-proven
      // emission above) — then clear it so this assertion is only about
      // what refresh() itself does.
      await expectLater(container.read(todayControllerProvider.future), throwsA(anything));
      fake.captured.clear();

      await container.read(todayControllerProvider.notifier).refresh();

      expect(fake.captured.whereType<RecoverableErrorEvent>(), isEmpty);
    });
  });
}

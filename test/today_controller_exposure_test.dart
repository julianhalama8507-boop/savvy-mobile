import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-025A (corrected): unit tests for `TodayController`'s exposure-
/// caching/idempotency model — the ACTUAL fix for the original bug (an
/// exposure_id derived purely from workspace/viewer/day/fingerprint could
/// never distinguish two real, separate presentations of the same
/// recommendation). See `TodayController`'s class docstring for the full
/// model this exercises: `recommendationFingerprint` identifies WHAT is
/// recommended; `exposure_id` (server-issued, only minted by
/// `POST .../shown`) identifies ONE concrete presentation.
Map<String, dynamic> _todayJson() => {
      'workspace_id': 'ws-1',
      'date': '2026-09-15',
      'day_state': 'IN_PROGRESS',
      'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
      'next_best_action': null,
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0, 'goal': 2000, 'remaining': 2000.0, 'pct': 0.0, 'over': false,
        'carbs': 0.0, 'protein': 0.0, 'fat': 0.0,
        'carbs_goal': 200, 'protein_goal': 150, 'fat_goal': 67,
      },
      'plan': <dynamic>[],
    };

NextBestAction _action({String fingerprint = 'fp-1'}) => NextBestAction(
      type: NextBestActionType.expiry,
      title: 'Magerquark heute verbrauchen',
      reason: 'Läuft morgen ab.',
      reasonFacts: const NextBestActionReasonFacts(count: 1),
      action: const NextBestActionActionPayload(
        destination: NextBestActionDestination.kitchen,
        itemIds: [1],
      ),
      recommendationFingerprint: fingerprint,
    );

class _RecordedShown {
  _RecordedShown(this.action, this.idempotencyKey);
  final NextBestAction action;
  final String idempotencyKey;
}

/// Records every call it receives; `shownExposureIds` lets a test control
/// exactly which `exposure_id` each successive `recordShown` call returns
/// (one entry consumed per call, in order) — this is what lets a test
/// prove two DIFFERENT exposure ids came back for two genuinely separate
/// shown submissions.
class _FakeTodayRepository implements TodayRepository {
  final List<_RecordedShown> shownCalls = [];
  final List<String> dismissedExposureIds = [];
  final List<String> snoozedExposureIds = [];
  final List<String> feedbackExposureIds = [];
  final List<String> acceptedExposureIds = [];

  /// Queue of exposure ids to return, one per `recordShown` call, in
  /// order. Defaults to `'exp-<n>'` (n = call count) if exhausted.
  final List<String> shownExposureIdQueue = [];

  /// When true, the NEXT `recordShown` call throws instead of succeeding
  /// (simulating a transient network failure) — consumed once.
  bool failNextShown = false;

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async =>
      TodayResponse.fromJson(_todayJson());

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();

  final List<String> replacedExposureIds = [];

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) async {
    replacedExposureIds.add(exposureId);
    return const TodayActionEventResult(id: 1, eventType: 'replaced', exposureId: 'x');
  }

  @override
  Future<TodayActionEventResult> recordShown(
    String workspaceId,
    NextBestAction action, {
    required String idempotencyKey,
  }) async {
    shownCalls.add(_RecordedShown(action, idempotencyKey));
    if (failNextShown) {
      failNextShown = false;
      throw StateError('simulated transient network failure');
    }
    final exposureId = shownExposureIdQueue.isNotEmpty
        ? shownExposureIdQueue.removeAt(0)
        : 'exp-${shownCalls.length}';
    return TodayActionEventResult(id: shownCalls.length, eventType: 'shown', exposureId: exposureId);
  }

  @override
  Future<TodayActionEventResult> dismiss(
    String workspaceId,
    String exposureId,
    DismissReason reason,
  ) async {
    dismissedExposureIds.add(exposureId);
    return TodayActionEventResult(id: 1, eventType: 'dismissed', exposureId: exposureId);
  }

  @override
  Future<TodayActionEventResult> snooze(
    String workspaceId,
    String exposureId,
    SnoozeWindow window,
  ) async {
    snoozedExposureIds.add(exposureId);
    return TodayActionEventResult(id: 1, eventType: 'snoozed', exposureId: exposureId);
  }

  @override
  Future<TodayActionEventResult> sendFeedback(
    String workspaceId,
    String exposureId, {
    required bool positive,
  }) async {
    feedbackExposureIds.add(exposureId);
    return TodayActionEventResult(
      id: 1, eventType: positive ? 'feedback_positive' : 'feedback_negative', exposureId: exposureId,
    );
  }

  @override
  Future<TodayActionAcceptResult> accept(
    String workspaceId,
    String exposureId,
    NextBestAction action,
  ) async {
    acceptedExposureIds.add(exposureId);
    return const TodayActionAcceptResult(accepted: true, completed: false);
  }
}

Future<(ProviderContainer, _FakeTodayRepository)> _makeContainer() async {
  final repo = _FakeTodayRepository();
  final container = ProviderContainer(overrides: [
    todayRepositoryProvider.overrideWithValue(repo),
    sessionControllerProvider.overrideWith(FakeSessionController.new),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    // `TodayController.accept` triggers `syncAllDomains` (real production
    // behavior — see that method's docstring), which reads every OTHER
    // domain's repository via the real `apiClientProvider`. Pointed at a
    // reserved, always-refused port so every such call fails FAST with a
    // plain connection error (never a 401 — no `response` object exists
    // for `onUnauthorized` to key off), which each domain controller's
    // own `AsyncValue.guard` already swallows harmlessly. Without this,
    // these tests would attempt REAL network calls to whatever backend
    // happens to be reachable at the real configured base URL.
    apiClientProvider.overrideWithValue(
      ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
    ),
  ]);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  return (container, repo);
}

void main() {
  test('one rendered exposure sends exactly one shown request', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    final action = _action();

    await controller.recordShownOnce(action);
    await controller.recordShownOnce(action);
    await controller.recordShownOnce(action);

    expect(repo.shownCalls.length, 1);
  });

  test('concurrent calls for the same fingerprint dedupe to one request', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    final action = _action();

    await Future.wait([
      controller.recordShownOnce(action),
      controller.recordShownOnce(action),
      controller.recordShownOnce(action),
    ]);

    expect(repo.shownCalls.length, 1);
  });

  test('a retry after a transient failure reuses the SAME idempotency key', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    final action = _action();

    repo.failNextShown = true;
    await controller.recordShownOnce(action); // swallowed (best-effort)
    await controller.recordShownOnce(action); // retry

    expect(repo.shownCalls.length, 2);
    expect(repo.shownCalls[0].idempotencyKey, repo.shownCalls[1].idempotencyKey);
  });

  test('dismiss uses the exposure_id returned by shown', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    final action = _action();
    repo.shownExposureIdQueue.add('exp-abc');

    await controller.dismiss(action, DismissReason.notNow);

    expect(repo.dismissedExposureIds, ['exp-abc']);
  });

  test('snooze/feedback/accept all use the exposure_id returned by shown', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);

    repo.shownExposureIdQueue.addAll(['exp-snooze', 'exp-feedback', 'exp-accept']);
    await controller.snooze(_action(fingerprint: 'fp-a'), SnoozeWindow.tomorrow);
    await controller.sendFeedback(_action(fingerprint: 'fp-b'), positive: true);
    await controller.accept(_action(fingerprint: 'fp-c'));

    expect(repo.snoozedExposureIds, ['exp-snooze']);
    expect(repo.feedbackExposureIds, ['exp-feedback']);
    expect(repo.acceptedExposureIds, ['exp-accept']);
  });

  test('a recommendation dismissed then resurfacing sends a NEW shown with a '
      'NEW idempotency key and yields a NEW exposure_id', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    final action = _action(fingerprint: 'fp-resurface');
    repo.shownExposureIdQueue.addAll(['exp-first', 'exp-second']);

    await controller.dismiss(action, DismissReason.notNow);
    expect(repo.shownCalls.length, 1);
    expect(repo.dismissedExposureIds, ['exp-first']);

    // The SAME underlying recommendation (same fingerprint) resurfaces
    // later (e.g. GET /today returns it again after suppression expires).
    await controller.recordShownOnce(action);

    expect(repo.shownCalls.length, 2);
    expect(repo.shownCalls[0].idempotencyKey, isNot(repo.shownCalls[1].idempotencyKey));

    // And that second exposure can independently be dismissed too.
    await controller.dismiss(action, DismissReason.alreadyDone);
    expect(repo.dismissedExposureIds, ['exp-first', 'exp-second']);
  });

  test('two different recommendations (different fingerprints) get independent '
      'exposures', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    repo.shownExposureIdQueue.addAll(['exp-x', 'exp-y']);

    await controller.recordShownOnce(_action(fingerprint: 'fp-x'));
    await controller.recordShownOnce(_action(fingerprint: 'fp-y'));

    expect(repo.shownCalls.length, 2);
    expect(repo.shownCalls[0].idempotencyKey, isNot(repo.shownCalls[1].idempotencyKey));
  });

  test('a failed shown write never blocks or throws out of recordShownOnce', () async {
    final (container, repo) = await _makeContainer();
    final controller = container.read(todayControllerProvider.notifier);
    repo.failNextShown = true;

    await controller.recordShownOnce(_action()); // must not throw
    expect(repo.shownCalls.length, 1);
  });
}

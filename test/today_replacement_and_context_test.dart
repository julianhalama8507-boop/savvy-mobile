import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-025B/C: `TodayController`'s context toggling and "Andere Idee"
/// replacement — proves the client sends explicit context to the backend
/// (never filters/reranks itself), that context defaults to empty/reset
/// per controller instance, and that replacement swaps the visible
/// primary from the SAME `alternatives` list the backend returned
/// (never a client reordering) while recording `replaced` for the
/// exposure being left behind.

Map<String, dynamic> _actionJson({
  required String type,
  required String fingerprint,
  List<Map<String, dynamic>> personalFitReasons = const [],
  List<String> contextEffects = const [],
}) => {
      'type': type,
      'title': 'Titel $fingerprint',
      'reason': 'Grund',
      'reason_facts': <String, dynamic>{},
      'action': {'destination': 'kitchen', 'item_ids': <dynamic>[]},
      'recommendation_fingerprint': fingerprint,
      'personal_fit_reasons': personalFitReasons,
      'context_effects': contextEffects,
    };

Map<String, dynamic> _todayJson({
  Map<String, dynamic>? nextBestAction,
  List<Map<String, dynamic>> alternatives = const [],
}) => {
      'workspace_id': 'test-workspace',
      'date': '2026-08-22',
      'day_state': 'IN_PROGRESS',
      'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
      'next_best_action': nextBestAction,
      'alternatives': alternatives,
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0, 'goal': 2000, 'remaining': 2000.0, 'pct': 0.0, 'over': false,
        'carbs': 0.0, 'protein': 0.0, 'fat': 0.0,
        'carbs_goal': 200, 'protein_goal': 150, 'fat_goal': 67,
      },
      'plan': <dynamic>[],
    };

class _FakeTodayRepository implements TodayRepository {
  final List<Set<TodayContext>> fetchContextCalls = [];
  final List<String> replacedExposureIds = [];
  final Map<String, String> exposureIdByFingerprint = {};
  int _nextExposureId = 0;

  Map<String, dynamic>? nextBestActionJson;
  List<Map<String, dynamic>> alternativesJson = const [];

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async {
    fetchContextCalls.add(context);
    return TodayResponse.fromJson(
      _todayJson(nextBestAction: nextBestActionJson, alternatives: alternativesJson),
    );
  }

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> recordShown(
      String workspaceId, NextBestAction action, {required String idempotencyKey}) async {
    final id = 'exp-${_nextExposureId++}';
    exposureIdByFingerprint[action.recommendationFingerprint] = id;
    return TodayActionEventResult(id: 1, eventType: 'shown', exposureId: id);
  }

  @override
  Future<TodayActionEventResult> dismiss(String workspaceId, String exposureId, DismissReason reason) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> snooze(String workspaceId, String exposureId, SnoozeWindow window) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> sendFeedback(String workspaceId, String exposureId, {required bool positive}) =>
      throw UnimplementedError();

  @override
  Future<TodayActionAcceptResult> accept(String workspaceId, String exposureId, NextBestAction action) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) async {
    replacedExposureIds.add(exposureId);
    return const TodayActionEventResult(id: 1, eventType: 'replaced', exposureId: 'x');
  }
}

void main() {
  test('a fresh controller starts with empty (reset) context', () async {
    final repo = _FakeTodayRepository()
      ..nextBestActionJson = _actionJson(type: 'expiry', fingerprint: 'fp-1');
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    expect(container.read(todayControllerProvider.notifier).activeContext, isEmpty);
    expect(repo.fetchContextCalls.single, isEmpty);
  });

  test('toggleContext sends the explicit context to the backend, both flags may coexist', () async {
    final repo = _FakeTodayRepository()
      ..nextBestActionJson = _actionJson(type: 'expiry', fingerprint: 'fp-1');
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    final controller = container.read(todayControllerProvider.notifier);
    await controller.toggleContext(TodayContext.noCooking);
    expect(repo.fetchContextCalls.last, {TodayContext.noCooking});
    expect(controller.activeContext, {TodayContext.noCooking});

    await controller.toggleContext(TodayContext.away);
    expect(repo.fetchContextCalls.last, {TodayContext.noCooking, TodayContext.away});

    // Toggling the SAME flag again turns it back off — no hidden precedence.
    await controller.toggleContext(TodayContext.noCooking);
    expect(repo.fetchContextCalls.last, {TodayContext.away});
  });

  group('toggleContext return value (POL-57 P1B — honest change/no-change '
      'signal for the UI)', () {
    test('returns true when the current recommendation is present and its '
        'fingerprint is unchanged by the toggle', () async {
      final repo = _FakeTodayRepository()
        ..nextBestActionJson = _actionJson(type: 'expiry', fingerprint: 'fp-stable');
      final container = ProviderContainer(overrides: [
        todayRepositoryProvider.overrideWithValue(repo),
        sessionControllerProvider.overrideWith(FakeSessionController.new),
        availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
      ]);
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.future);
      await container.read(todayControllerProvider.future);

      final unchanged = await container
          .read(todayControllerProvider.notifier)
          .toggleContext(TodayContext.noCooking);

      expect(unchanged, isTrue);
    });

    test('returns false when the toggle produces a genuinely different '
        'recommendation', () async {
      final repo = _FakeTodayRepository()
        ..nextBestActionJson = _actionJson(type: 'expiry', fingerprint: 'fp-before');
      final container = ProviderContainer(overrides: [
        todayRepositoryProvider.overrideWithValue(repo),
        sessionControllerProvider.overrideWith(FakeSessionController.new),
        availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
      ]);
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.future);
      await container.read(todayControllerProvider.future);

      // Simulate the backend genuinely reranking once no_cooking is active.
      repo.nextBestActionJson =
          _actionJson(type: 'shopping_shortfall', fingerprint: 'fp-after');
      final unchanged = await container
          .read(todayControllerProvider.notifier)
          .toggleContext(TodayContext.noCooking);

      expect(unchanged, isFalse);
    });

    test('returns false when there is no current recommendation at all — '
        'never claims "considered" for nothing', () async {
      final repo = _FakeTodayRepository()..nextBestActionJson = null;
      final container = ProviderContainer(overrides: [
        todayRepositoryProvider.overrideWithValue(repo),
        sessionControllerProvider.overrideWith(FakeSessionController.new),
        availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
      ]);
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.future);
      await container.read(todayControllerProvider.future);

      final unchanged = await container
          .read(todayControllerProvider.notifier)
          .toggleContext(TodayContext.noCooking);

      expect(unchanged, isFalse);
    });
  });

  test('replacePrimaryWithAlternative records `replaced` and swaps to the SAME alternative, unaltered', () async {
    final primaryJson = _actionJson(type: 'expiry', fingerprint: 'fp-primary');
    final altJson = _actionJson(
      type: 'nutrition_gap', fingerprint: 'fp-alt',
      personalFitReasons: [
        {'code': 'recent_positive_feedback', 'evidence_count': 3, 'window_days': 14},
      ],
    );
    final repo = _FakeTodayRepository()
      ..nextBestActionJson = primaryJson
      ..alternativesJson = [altJson];
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    final initial = await container.read(todayControllerProvider.future);
    final primary = initial.nextBestAction!;
    final alternative = initial.alternatives.single;
    expect(alternative.recommendationFingerprint, 'fp-alt');
    expect(alternative.personalFitReasons.single.code, 'recent_positive_feedback');

    final controller = container.read(todayControllerProvider.notifier);
    // Ensure `shown` was recorded for the primary first (mirrors what the
    // real card widget does in initState) so replace has a real exposure.
    await controller.recordShownOnce(primary);
    await controller.replacePrimaryWithAlternative(primary, alternative);

    expect(repo.replacedExposureIds, [repo.exposureIdByFingerprint['fp-primary']]);
    final after = container.read(todayControllerProvider).value!;
    // Swapped to EXACTLY the alternative the backend sent — never
    // reranked/recomputed client-side.
    expect(after.nextBestAction, same(alternative));
    expect(after.alternatives, isEmpty);
  });

  test('replacePrimaryWithAlternative never calls markMealDone/accept (no domain mutation)', () async {
    final primaryJson = _actionJson(type: 'expiry', fingerprint: 'fp-primary');
    final altJson = _actionJson(type: 'shopping_shortfall', fingerprint: 'fp-alt');
    final repo = _FakeTodayRepository()
      ..nextBestActionJson = primaryJson
      ..alternativesJson = [altJson];
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    final initial = await container.read(todayControllerProvider.future);
    final controller = container.read(todayControllerProvider.notifier);
    await controller.recordShownOnce(initial.nextBestAction!);

    // markMealDone/accept both `throw UnimplementedError()` in this fake —
    // if replace ever called either, this test would throw and fail.
    await controller.replacePrimaryWithAlternative(
      initial.nextBestAction!, initial.alternatives.single,
    );
  });
}

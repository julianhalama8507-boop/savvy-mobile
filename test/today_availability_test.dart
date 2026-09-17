import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/fake_session_controller.dart';

/// SPEC-029A: proves the Today <-> Availability wiring itself — a
/// CONFIDENT `busy` read becomes `context=busy` on the request; `free`/
/// `unknown` send nothing; the pre-existing manual `no_cooking`/`away`
/// context stays completely independent; and a Today fetch never triggers
/// the OS permission dialog.

Map<String, dynamic> _todayJson() => {
      'workspace_id': 'test-workspace',
      'date': '2026-09-16',
      'day_state': 'IN_PROGRESS',
      'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
      'next_best_action': null,
      'alternatives': <dynamic>[],
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0, 'goal': 2000, 'remaining': 2000.0, 'pct': 0.0, 'over': false,
        'carbs': 0.0, 'protein': 0.0, 'fat': 0.0,
        'carbs_goal': 200, 'protein_goal': 150, 'fat_goal': 67,
      },
      'plan': <dynamic>[],
    };

class _RecordingTodayRepository implements TodayRepository {
  final List<({Set<TodayContext> context, bool busy})> calls = [];

  @override
  Future<TodayResponse> fetchToday(
    String workspaceId, {
    Set<TodayContext> context = const {},
    bool busy = false,
  }) async {
    calls.add((context: context, busy: busy));
    return TodayResponse.fromJson(_todayJson());
  }

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> recordShown(String workspaceId, NextBestAction action,
          {required String idempotencyKey}) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> dismiss(String workspaceId, String exposureId, DismissReason reason) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> snooze(String workspaceId, String exposureId, SnoozeWindow window) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> sendFeedback(String workspaceId, String exposureId, {required bool positive}) =>
      throw UnimplementedError();
  @override
  Future<TodayActionAcceptResult> accept(String workspaceId, String exposureId, NextBestAction action) =>
      throw UnimplementedError();
}

/// Fixed-result fake — also fails the test loudly if `connect()` (the ONLY
/// path that may show the OS permission dialog) is ever invoked from a
/// Today-triggered code path.
class _FixedAvailabilityController extends AvailabilityController {
  _FixedAvailabilityController(this._result);

  final AvailabilityState _result;

  @override
  Future<AvailabilityUiState> build() async => const AvailabilityUiState(
        enabled: true,
        permission: AvailabilityPermissionState.granted,
      );

  @override
  Future<AvailabilityState> computeAvailabilityForToday() async => _result;

  @override
  Future<void> connect() {
    fail('Today must never call AvailabilityController.connect() — that is '
        'the ONLY path allowed to show the OS permission dialog.');
  }
}

ProviderContainer _containerFor(_RecordingTodayRepository repo, AvailabilityState availability) {
  final container = ProviderContainer(overrides: [
    todayRepositoryProvider.overrideWithValue(repo),
    sessionControllerProvider.overrideWith(FakeSessionController.new),
    availabilityControllerProvider.overrideWith(() => _FixedAvailabilityController(availability)),
  ]);
  return container;
}

void main() {
  test('busy: CONFIDENT busy read -> repository receives busy=true', () async {
    final repo = _RecordingTodayRepository();
    final container = _containerFor(repo, AvailabilityState.busy);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    expect(repo.calls.single.busy, isTrue);
  });

  test('free: no availability context is ever sent', () async {
    final repo = _RecordingTodayRepository();
    final container = _containerFor(repo, AvailabilityState.free);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    expect(repo.calls.single.busy, isFalse);
  });

  test('unknown: no availability context is ever sent', () async {
    final repo = _RecordingTodayRepository();
    final container = _containerFor(repo, AvailabilityState.unknown);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    expect(repo.calls.single.busy, isFalse);
  });

  test('manual no_cooking/away context stays independent of the busy signal', () async {
    final repo = _RecordingTodayRepository();
    final container = _containerFor(repo, AvailabilityState.busy);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    await container.read(todayControllerProvider.future);

    await container.read(todayControllerProvider.notifier).toggleContext(TodayContext.noCooking);

    final last = repo.calls.last;
    expect(last.busy, isTrue, reason: 'busy must still be sent alongside manual context');
    expect(last.context, {TodayContext.noCooking});
  });

  test('busy never becomes a manual, user-selectable context value', () {
    // Structural guard: if a future change ever added `busy` to the
    // manual-context enum, this would start failing — `busy` must only
    // ever reach the backend via `TodayRepository.fetchToday`'s separate
    // `busy` parameter, never as a `TodayContext` chip.
    expect(TodayContext.values, [TodayContext.noCooking, TodayContext.away]);
  });

  test('a Today fetch never calls AvailabilityController.connect() (no OS permission dialog)', () async {
    final repo = _RecordingTodayRepository();
    final container = _containerFor(repo, AvailabilityState.busy);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);
    // Reaching this line without the fake's connect() override firing
    // `fail(...)` (via build()/refresh()) is the assertion itself.
    await container.read(todayControllerProvider.future);
    await container.read(todayControllerProvider.notifier).refresh();
  });
}

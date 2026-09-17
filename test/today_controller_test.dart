import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// SPEC-016A — `TodayController` surfaces `next_best_action` exactly as the
/// backend returns it.
///
/// Also serves as the "dead contract" regression for the removed
/// `skip`/`reroll` client calls: `FakeTodayRepository` below implements the
/// CURRENT `TodayRepository` interface only (`fetchToday` / `markMealDone`)
/// — it could not compile with `@override` methods for `skipMeal`/
/// `rerollMeal` any more, since the active backend never exposed those
/// endpoints (see `today_repository.dart`'s docstring) and the client no
/// longer pretends otherwise.

Map<String, dynamic> _todayJson({Map<String, dynamic>? nextBestAction}) => {
      'workspace_id': 'test-workspace',
      'date': '2026-08-22',
      'day_state': 'IN_PROGRESS',
      'recommendation': {
        'plan_id': null,
        'slot': null,
        'recipe': null,
        'reason': null,
      },
      'next_best_action': nextBestAction,
      'tiles': <dynamic>[],
      'macros': {
        'total': 0.0,
        'goal': 2000,
        'remaining': 2000.0,
        'pct': 0.0,
        'over': false,
        'carbs': 0.0,
        'protein': 0.0,
        'fat': 0.0,
        'carbs_goal': 200,
        'protein_goal': 150,
        'fat_goal': 67,
      },
      'plan': <dynamic>[],
    };

class FakeTodayRepository implements TodayRepository {
  Map<String, dynamic>? nextBestActionJson;

  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async =>
      TodayResponse.fromJson(_todayJson(nextBestAction: nextBestActionJson));

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) =>
      throw UnimplementedError();

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) async =>
      const MagicTapResult(
        planId: 'fake-plan-id',
        status: 'done',
        loggedKcal: 500,
        deductions: [],
      );

  // SPEC-025A: minimal stubs — no test in this file exercises the Action
  // Lifecycle write calls; see `next_best_action_card_test.dart` for that.
  @override
  Future<TodayActionEventResult> recordShown(
          String workspaceId, NextBestAction action,
          {required String idempotencyKey}) async =>
      const TodayActionEventResult(id: 1, eventType: 'shown', exposureId: 'x');

  @override
  Future<TodayActionEventResult> dismiss(
          String workspaceId, String exposureId, DismissReason reason) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'dismissed', exposureId: 'x');

  @override
  Future<TodayActionEventResult> snooze(
          String workspaceId, String exposureId, SnoozeWindow window) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'snoozed', exposureId: 'x');

  @override
  Future<TodayActionEventResult> sendFeedback(
          String workspaceId, String exposureId,
          {required bool positive}) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'feedback_positive', exposureId: 'x');

  @override
  Future<TodayActionAcceptResult> accept(
          String workspaceId, String exposureId, NextBestAction action) async =>
      const TodayActionAcceptResult(accepted: true, completed: false);
}

void main() {
  test('build() surfaces a null next_best_action as null', () async {
    final repo = FakeTodayRepository();
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);

    final result = await container.read(todayControllerProvider.future);
    expect(result.nextBestAction, isNull);
  });

  test('build() surfaces a real next_best_action from the backend',
      () async {
    final repo = FakeTodayRepository()
      ..nextBestActionJson = {
        'type': 'nutrition_gap',
        'title': '58 g Protein offen',
        'reason': 'Dein heutiges Proteinziel ist noch deutlich offen.',
        'reason_facts': {'remaining_protein_g': 58.0},
        'action': {'destination': 'nutrition', 'item_ids': <dynamic>[]},
      };
    final container = ProviderContainer(overrides: [
      todayRepositoryProvider.overrideWithValue(repo),
      sessionControllerProvider.overrideWith(FakeSessionController.new),
      availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ]);
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.future);

    final result = await container.read(todayControllerProvider.future);
    expect(result.nextBestAction?.type, NextBestActionType.nutritionGap);
    expect(result.nextBestAction?.title, '58 g Protein offen');
  });
}

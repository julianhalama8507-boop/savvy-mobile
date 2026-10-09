import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../auth/state/session_controller.dart';
import '../../shopping/state/shopping_controller.dart';
import '../../today/state/today_controller.dart';
import '../data/meals_repository.dart';
import '../models/meal_plan_models.dart';

/// POL-57 P0E — the Weekly Planner's UI-facing state. Owns the
/// generate-and-propagate sequence: create real `MealPlanItem` rows, then
/// refresh Today (so a today-dated created meal becomes the existing
/// `planned_meal` Next Best Action — no separate wiring needed, see
/// `savvy/domain/today/decision.py::_planned_meal_candidate`) and apply the
/// updated plan to the Shopping list (the same `applyPlanToList` every
/// other plan-affecting mutation already calls) — one user action updating
/// every affected system, per this app's own consistency principle.
class WeeklyPlanState {
  const WeeklyPlanState({
    this.isGenerating = false,
    this.result,
    this.error,
  });

  final bool isGenerating;
  final WeeklyPlanResult? result;
  final String? error;

  WeeklyPlanState copyWith({
    bool? isGenerating,
    WeeklyPlanResult? result,
    bool clearResult = false,
    String? error,
    bool clearError = false,
  }) {
    return WeeklyPlanState(
      isGenerating: isGenerating ?? this.isGenerating,
      result: clearResult ? null : (result ?? this.result),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class WeeklyPlanController extends AutoDisposeNotifier<WeeklyPlanState> {
  @override
  WeeklyPlanState build() => const WeeklyPlanState();

  Future<void> generate({
    required WeeklyPlanMode mode,
    required WeeklyPlanDietary dietary,
  }) async {
    if (state.isGenerating) return;
    state = state.copyWith(isGenerating: true, clearError: true, clearResult: true);
    try {
      final result = await ref.read(mealsRepositoryProvider).generateWeeklyPlan(
            ref.read(activeWorkspaceIdProvider),
            mode: mode,
            dietary: dietary,
          );
      state = state.copyWith(isGenerating: false, result: result);

      // Propagate to the rest of the app — never leave Today/Shopping
      // stale after a successful plan.
      await Future.wait<void>([
        ref.read(todayControllerProvider.notifier).refresh(),
        if (result.created.isNotEmpty)
          ref.read(shoppingControllerProvider.notifier).applyPlanToList(),
      ]);
    } catch (e) {
      state = state.copyWith(
        isGenerating: false,
        error: e is ApiException ? e.message : 'Plan konnte nicht erstellt werden.',
      );
    }
  }

  void reset() => state = const WeeklyPlanState();
}

final weeklyPlanControllerProvider =
    AutoDisposeNotifierProvider<WeeklyPlanController, WeeklyPlanState>(
        WeeklyPlanController.new);

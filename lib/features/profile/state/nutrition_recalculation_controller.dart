import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../calories/state/calories_controller.dart';
import '../../today/state/today_controller.dart';
import '../data/profile_repository.dart';
import '../models/profile_models.dart';
import 'profile_controller.dart';

/// Transient UI state for the "Ziel neu berechnen" flow (SPEC-015A).
///
/// Deliberately separate from [ProfileController]/[ProfileState]: opening
/// the recalculation sheet, picking a goal, previewing and confirming must
/// never force the whole Profile screen into a loading state — only this
/// small, screen-local flow.
class RecalculationState {
  const RecalculationState({
    this.goalType,
    this.weightChangeRateKgPerWeek,
    this.isCalculating = false,
    this.isConfirming = false,
    this.preview,
    this.calorieAdjustmentKcal = 0,
    this.staleConflict = false,
    this.error,
  });

  final GoalType? goalType;
  final double? weightChangeRateKgPerWeek;
  final bool isCalculating;
  final bool isConfirming;

  /// The preview currently under review. Cleared whenever the goal input
  /// changes (a stale preview for a different goal must never be
  /// confirmable) and after a 409 conflict (never auto-confirm — the user
  /// must explicitly review the fresh recommendation again).
  final NutritionBaselinePreview? preview;

  /// POL-57 pre-beta pass — the "-50/+50" adjustment relative to
  /// [preview]'s own `dailyCalories`. Local display arithmetic only; the
  /// backend recalculates the real target/macros for the adjusted figure
  /// on confirm (see [ProfileRepository.confirmNutritionBaseline]).
  final int calorieAdjustmentKcal;

  /// True right after a 409: the body profile changed since this preview
  /// was calculated. The UI must explain this and require a fresh
  /// calculate + explicit re-confirm — never retry the same confirm.
  final bool staleConflict;

  final String? error;

  bool get canCalculate =>
      goalType != null &&
      (goalType != GoalType.weightChange || weightChangeRateKgPerWeek != null);

  RecalculationState copyWith({
    GoalType? goalType,
    double? weightChangeRateKgPerWeek,
    bool clearWeightChangeRate = false,
    bool? isCalculating,
    bool? isConfirming,
    NutritionBaselinePreview? preview,
    bool clearPreview = false,
    int? calorieAdjustmentKcal,
    bool? staleConflict,
    String? error,
    bool clearError = false,
  }) {
    return RecalculationState(
      goalType: goalType ?? this.goalType,
      weightChangeRateKgPerWeek: clearWeightChangeRate
          ? null
          : (weightChangeRateKgPerWeek ?? this.weightChangeRateKgPerWeek),
      isCalculating: isCalculating ?? this.isCalculating,
      isConfirming: isConfirming ?? this.isConfirming,
      preview: clearPreview ? null : (preview ?? this.preview),
      // A cleared preview invalidates any adjustment made relative to it —
      // 0 is the only value still guaranteed meaningful for whatever
      // preview (if any) comes next.
      calorieAdjustmentKcal:
          clearPreview ? 0 : (calorieAdjustmentKcal ?? this.calorieAdjustmentKcal),
      staleConflict: staleConflict ?? this.staleConflict,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Owns one open "Ziel neu berechnen" flow. Scoped `autoDispose` — a fresh
/// instance backs every time the recalculation sheet opens, so previous
/// runs never leak goal/preview state into a new one.
class NutritionRecalculationController extends AutoDisposeNotifier<RecalculationState> {
  @override
  RecalculationState build() => const RecalculationState();

  /// Seeds the goal input from the existing confirmed baseline, if any —
  /// the same goal semantics as onboarding, preselected rather than forcing
  /// the user to re-pick a goal they already chose (CTO goal-semantics
  /// decision: no separate "Profile goal" concept).
  void initializeFromExisting(NutritionBaseline? existing) {
    if (existing == null) return;
    state = state.copyWith(
      goalType: existing.goalType,
      weightChangeRateKgPerWeek: existing.weightChangeRateKgPerWeek,
    );
  }

  void selectGoal(GoalType goalType) {
    state = RecalculationState(
      goalType: goalType,
      weightChangeRateKgPerWeek:
          goalType == GoalType.weightChange ? state.weightChangeRateKgPerWeek : null,
    );
  }

  void setWeightChangeRate(double rate) {
    state = state.copyWith(weightChangeRateKgPerWeek: rate, clearPreview: true, clearError: true);
  }

  /// Requests a fresh preview. Never invents calories/macros client-side —
  /// the response is displayed exactly as the backend returns it.
  Future<void> calculate() async {
    if (state.isCalculating || !state.canCalculate) return;
    state = state.copyWith(
      isCalculating: true,
      clearError: true,
      staleConflict: false,
      clearPreview: true,
    );
    try {
      final preview = await ref.read(profileRepositoryProvider).calculateNutritionBaseline(
            goalType: state.goalType!,
            weightChangeRateKgPerWeek: state.weightChangeRateKgPerWeek,
          );
      state = state.copyWith(isCalculating: false, preview: preview);
    } on ApiException catch (e) {
      state = state.copyWith(isCalculating: false, error: e.message);
    } catch (e) {
      state = state.copyWith(isCalculating: false, error: 'Berechnung fehlgeschlagen: $e');
    }
  }

  /// POL-57 pre-beta pass — the "-50/+50" adjustment controls. Pure local
  /// display arithmetic; see [RecalculationState.calorieAdjustmentKcal].
  static const int calorieAdjustmentStepKcal = 50;
  static const int maxCalorieAdjustmentMagnitudeKcal = 500;

  void adjustCalorieTarget(int deltaKcal) {
    if (state.preview == null) return;
    final next = (state.calorieAdjustmentKcal + deltaKcal).clamp(
      -maxCalorieAdjustmentMagnitudeKcal,
      maxCalorieAdjustmentMagnitudeKcal,
    );
    state = state.copyWith(calorieAdjustmentKcal: next);
  }

  /// Confirms exactly the preview the user reviewed. On a 409 (body profile
  /// changed since the preview was calculated), the stale preview is
  /// dropped and [staleConflict] is set — the caller must show that
  /// explanation and require a fresh [calculate] + explicit re-confirm.
  /// Never retried automatically.
  ///
  /// On success, refreshes [ProfileController] and invalidates Today /
  /// the calorie log — the same cross-domain refresh pattern
  /// `CaloriesLogController` already uses after a mutation — so the new
  /// target appears everywhere it's displayed without a manual patch.
  Future<bool> confirm() async {
    final preview = state.preview;
    final goalType = state.goalType;
    if (preview == null || goalType == null || state.isConfirming) return false;

    state = state.copyWith(isConfirming: true, clearError: true, staleConflict: false);
    try {
      await ref.read(profileRepositoryProvider).confirmNutritionBaseline(
            preview: preview,
            goalType: goalType,
            weightChangeRateKgPerWeek: state.weightChangeRateKgPerWeek,
            calorieAdjustmentKcal: state.calorieAdjustmentKcal,
          );
      await ref.read(profileControllerProvider.notifier).refresh();
      ref.invalidate(todayControllerProvider);
      ref.invalidate(caloriesLogControllerProvider);
      state = state.copyWith(isConfirming: false, clearPreview: true);
      return true;
    } on ApiException catch (e) {
      if (e.isConflict) {
        state = state.copyWith(isConfirming: false, staleConflict: true, clearPreview: true);
      } else {
        state = state.copyWith(isConfirming: false, error: e.message);
      }
      return false;
    } catch (e) {
      state = state.copyWith(isConfirming: false, error: 'Bestätigung fehlgeschlagen: $e');
      return false;
    }
  }
}

final nutritionRecalculationControllerProvider = AutoDisposeNotifierProvider<
    NutritionRecalculationController, RecalculationState>(
  NutritionRecalculationController.new,
);

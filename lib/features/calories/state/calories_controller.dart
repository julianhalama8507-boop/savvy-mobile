import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/network/api_exception.dart';
import '../../today/state/today_controller.dart';
import '../data/calories_repository.dart';
import '../models/calories_models.dart';
import '../models/food_search_models.dart';

/// Owns today's individual calorie-log rows ("what did I log").
///
/// HARD RULE (SPEC-011B Phase 1): this controller does **not** compute or
/// cache a daily total, and no widget should derive one by summing
/// [CaloriesLogController]'s list. The canonical daily aggregate is
/// `MacroSummary`, owned by [todayControllerProvider] and read from
/// `GET /today/{workspace_id}`. This controller only answers "what did I
/// log" — [CaloriesScreen] reads the aggregate from Today separately and
/// renders both side by side.
class CaloriesLogController
    extends AutoDisposeAsyncNotifier<List<CalorieLogEntry>> {
  @override
  Future<List<CalorieLogEntry>> build() {
    return ref
        .watch(caloriesRepositoryProvider)
        .fetchTodayLogs(ref.watch(activeWorkspaceIdProvider));
  }

  Future<void> refresh() async {
    state = const AsyncLoading<List<CalorieLogEntry>>().copyWithPrevious(state);
    state = await AsyncValue.guard(
      () => ref
          .read(caloriesRepositoryProvider)
          .fetchTodayLogs(ref.read(activeWorkspaceIdProvider)),
    );
  }

  /// Creates a manual (or scan-confirmed, later) log entry, then refreshes
  /// both this list and the canonical Today aggregate so Dashboard and the
  /// Nutrition world converge on the same backend result immediately.
  ///
  /// Throws [ApiException] on failure — the caller (the log sheet) shows an
  /// inline error and leaves the form open so nothing typed is lost.
  Future<void> createLog(FoodLogRequest request) async {
    await ref
        .read(caloriesRepositoryProvider)
        .logFood(ref.read(activeWorkspaceIdProvider), request);
    await Future.wait<void>([
      refresh(),
      ref.read(todayControllerProvider.notifier).refresh(),
    ]);
  }

  /// Creates a catalog-based (USDA search or OpenFoodFacts barcode) log
  /// entry, then refreshes both this list and Today — mirrors [createLog]
  /// exactly, just against the SPEC-015C `/logs/from-food` command. The
  /// backend computes and persists the actual kcal/macros; nothing here
  /// ever submits a client-side nutrition figure.
  Future<void> logFromFood(LogFromFoodRequest request) async {
    await ref
        .read(caloriesRepositoryProvider)
        .logFromFood(ref.read(activeWorkspaceIdProvider), request);
    await Future.wait<void>([
      refresh(),
      ref.read(todayControllerProvider.notifier).refresh(),
    ]);
  }

  /// Runs a free-text (or, once real audio capture lands, transcribed
  /// voice) meal description through the AI Gateway's nutrition-log-draft
  /// endpoint (POL-57 pre-beta pass).
  ///
  /// READ-ONLY — the backend never persists a log entry from this call, so
  /// unlike every mutation in this controller, no refresh/domain-sync
  /// follows: there is no new canonical state to refresh anywhere. The
  /// resulting draft is only ever persisted if the user confirms it via
  /// the existing [createLog].
  Future<NutritionLogDraftResult> runNutritionLogDraft(
    String transcript,
  ) async {
    final repository = ref.read(caloriesRepositoryProvider);
    final workspaceId = ref.read(activeWorkspaceIdProvider);
    try {
      return await repository.extractNutritionLogDraft(workspaceId, transcript);
    } on ApiException catch (e) {
      // A second food right after the first hits the gateway's minimum interval.
      // Estimating writes nothing, so waiting the stated time and asking ONCE
      // more is safe; the food is never dropped.
      if (e.errorCode != 'ai_debounced') rethrow;
      final raw = e.detail?['retry_after'];
      final seconds = raw is num ? raw.toDouble() : 1.0;
      await Future<void>.delayed(
        Duration(milliseconds: (seconds.clamp(0.2, 3.0) * 1000).ceil() + 100),
      );
      return repository.extractNutritionLogDraft(workspaceId, transcript);
    }
  }

  /// Deletes one entry, then refreshes both this list and Today. Errors
  /// propagate to the caller so the row can show a real failure instead of
  /// silently reappearing.
  Future<void> deleteLog(String logId) async {
    await ref
        .read(caloriesRepositoryProvider)
        .deleteLog(ref.read(activeWorkspaceIdProvider), logId);
    await Future.wait<void>([
      refresh(),
      ref.read(todayControllerProvider.notifier).refresh(),
    ]);
  }
}

final caloriesLogControllerProvider = AsyncNotifierProvider.autoDispose<
    CaloriesLogController, List<CalorieLogEntry>>(CaloriesLogController.new);

/// Ephemeral, per-row/per-form UI state that does not belong on the async
/// log list itself: which log is mid-delete (so its row shows a spinner and
/// its delete button can't be tapped twice), and whether a manual-log
/// submit is in flight (so the submit button locks against double-submit).
///
/// Kept as a separate provider — same reasoning as `ownerFilterProvider` in
/// the Kitchen feature — so these UI-only flags don't tear down and rebuild
/// the async data state when they change.
class CaloriesUiState {
  const CaloriesUiState({
    this.isSubmitting = false,
    this.deletingLogId,
    this.submitError,
  });

  final bool isSubmitting;
  final String? deletingLogId;
  final String? submitError;

  bool isDeleting(String logId) => deletingLogId == logId;

  CaloriesUiState copyWith({
    bool? isSubmitting,
    String? deletingLogId,
    bool clearDeletingLogId = false,
    String? submitError,
    bool clearSubmitError = false,
  }) {
    return CaloriesUiState(
      isSubmitting: isSubmitting ?? this.isSubmitting,
      deletingLogId:
          clearDeletingLogId ? null : (deletingLogId ?? this.deletingLogId),
      submitError: clearSubmitError ? null : (submitError ?? this.submitError),
    );
  }
}

class CaloriesUiController extends AutoDisposeNotifier<CaloriesUiState> {
  @override
  CaloriesUiState build() => const CaloriesUiState();

  /// Submits a manual log entry. Guards against double-submit by ignoring
  /// a second call while one is already in flight.
  Future<bool> submitManualLog(FoodLogRequest request) async {
    if (state.isSubmitting) return false;
    state = state.copyWith(isSubmitting: true, clearSubmitError: true);
    try {
      await ref.read(caloriesLogControllerProvider.notifier).createLog(request);
      state = state.copyWith(isSubmitting: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isSubmitting: false, submitError: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        submitError: 'Eintrag fehlgeschlagen: $e',
      );
      return false;
    }
  }

  /// Submits a catalog-based log entry (USDA search or OpenFoodFacts
  /// barcode). Shares the same [isSubmitting] guard as [submitManualLog] —
  /// the two are mutually exclusive UI paths (manual sheet vs. food-search
  /// sheet), so one shared in-flight flag is simpler than two.
  Future<bool> submitFromFood(LogFromFoodRequest request) async {
    if (state.isSubmitting) return false;
    state = state.copyWith(isSubmitting: true, clearSubmitError: true);
    try {
      await ref.read(caloriesLogControllerProvider.notifier).logFromFood(request);
      state = state.copyWith(isSubmitting: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isSubmitting: false, submitError: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        submitError: 'Eintrag fehlgeschlagen: $e',
      );
      return false;
    }
  }

  /// Deletes a log entry. Guards against double-tap by ignoring a second
  /// delete while one for the same (or any) row is already in flight.
  Future<bool> deleteLog(String logId) async {
    if (state.deletingLogId != null) return false;
    state = state.copyWith(deletingLogId: logId, clearSubmitError: true);
    try {
      await ref.read(caloriesLogControllerProvider.notifier).deleteLog(logId);
      state = state.copyWith(clearDeletingLogId: true);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(clearDeletingLogId: true, submitError: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(
        clearDeletingLogId: true,
        submitError: 'Löschen fehlgeschlagen: $e',
      );
      return false;
    }
  }
}

final caloriesUiControllerProvider =
    AutoDisposeNotifierProvider<CaloriesUiController, CaloriesUiState>(
        CaloriesUiController.new);

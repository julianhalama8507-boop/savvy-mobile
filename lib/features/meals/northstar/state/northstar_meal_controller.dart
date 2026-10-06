import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/api_exception.dart';
import '../../../auth/state/session_controller.dart';
import '../../../kitchen/state/inventory_controller.dart';
import '../../../shopping/state/northstar_shopping_controller.dart';
import '../../../today/data/today_repository.dart';
import '../../../today/state/today_controller.dart';
import '../data/northstar_meal_repository.dart';
import '../models/northstar_meal_models.dart';

/// The single source of truth of the Meal Surface (card AND fullscreen).
/// Fullscreen is only a layout; it reads exactly this state.
class NorthstarMealState {
  const NorthstarMealState({
    required this.date,
    required this.selected,
    this.slots = const {},
    this.busy = false,
    this.actionError,
  });

  /// `YYYY-MM-DD` of the day shown.
  final String date;
  final MealSlotKind selected;
  final Map<MealSlotKind, AsyncValue<MealSlotState>> slots;

  /// An Edit / Refresh / Done request is in flight (buttons disabled).
  final bool busy;
  final String? actionError;

  AsyncValue<MealSlotState>? get selectedSlot => slots[selected];

  NorthstarMealState copyWith({
    MealSlotKind? selected,
    Map<MealSlotKind, AsyncValue<MealSlotState>>? slots,
    bool? busy,
    String? actionError,
    bool clearActionError = false,
  }) => NorthstarMealState(
    date: date,
    selected: selected ?? this.selected,
    slots: slots ?? this.slots,
    busy: busy ?? this.busy,
    actionError: clearActionError ? null : (actionError ?? this.actionError),
  );
}

String formatMealDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Local-time windows of the three meal slots (start hour inclusive):
/// breakfast before [lunchStartHour], lunch from [lunchStartHour] until
/// [dinnerStartHour], dinner from [dinnerStartHour] on.
const int lunchStartHour = 11;
const int dinnerStartHour = 16;

/// Presentation default only: which slot the surface opens on. Evaluated ONCE
/// when the controller is built, so the clock never overrides a slot the user
/// picked later. The backend owns what each slot contains.
MealSlotKind initialMealSlot(DateTime now) {
  if (now.hour < lunchStartHour) return MealSlotKind.breakfast;
  if (now.hour < dinnerStartHour) return MealSlotKind.lunch;
  return MealSlotKind.dinner;
}

/// The user's daily calorie target in kcal as the backend reports it through
/// the Today payload, or `null` while unknown (not loaded, failed, or not set -
/// the backend sends 0 for "no confirmed target"). Overridable in tests.
final dailyCalorieTargetProvider = Provider.autoDispose<int?>((ref) {
  final goal = ref.watch(
    todayControllerProvider.select((today) => today.valueOrNull?.macros.goal),
  );
  return goal != null && goal > 0 ? goal : null;
});

/// Overridable clock seam (tests pin the day).
final mealSurfaceClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final northstarMealControllerProvider =
    NotifierProvider.autoDispose<NorthstarMealController, NorthstarMealState>(
      NorthstarMealController.new,
    );

class NorthstarMealController extends AutoDisposeNotifier<NorthstarMealState> {
  bool _disposed = false;

  @override
  NorthstarMealState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    final now = ref.read(mealSurfaceClockProvider)();
    final initial = NorthstarMealState(
      date: formatMealDate(now),
      selected: initialMealSlot(now),
    );
    Future.microtask(_bootstrap);
    return initial;
  }

  String get _workspace => ref.read(activeWorkspaceIdProvider);
  NorthstarMealRepository get _repo =>
      ref.read(northstarMealRepositoryProvider);

  Future<void> _bootstrap() async {
    // One read-only fetch of the day, then decide ONLY the selected slot.
    try {
      final day = await _repo.fetchDay(_workspace, state.date);
      if (_disposed) return;
      final slots = {
        for (final s in day.slots) s.slot: AsyncValue<MealSlotState>.data(s),
      };
      state = state.copyWith(slots: slots);
    } catch (error, stack) {
      if (_disposed) return;
      state = state.copyWith(
        slots: {
          ...state.slots,
          state.selected: AsyncValue<MealSlotState>.error(error, stack),
        },
      );
      return;
    }
    await _ensure(state.selected);
  }

  Future<void> retry() async {
    state = state.copyWith(
      slots: {...state.slots}..remove(state.selected),
      clearActionError: true,
    );
    await _bootstrap();
  }

  Future<void> select(MealSlotKind slot) async {
    if (slot == state.selected) return;
    state = state.copyWith(selected: slot, clearActionError: true);
    final current = state.slots[slot]?.valueOrNull;
    if (current == null ||
        (current.meal == null && current.unavailableReason == null)) {
      await _ensure(slot);
    }
  }

  Future<void> _ensure(MealSlotKind slot) async {
    final existing = state.slots[slot]?.valueOrNull;
    if (existing?.meal != null) return;
    state = state.copyWith(
      slots: {...state.slots, slot: const AsyncValue<MealSlotState>.loading()},
    );
    try {
      final result = await _repo.ensureSlot(
        _workspace,
        date: state.date,
        slot: slot,
      );
      if (_disposed) return;
      state = state.copyWith(
        slots: {...state.slots, slot: AsyncValue.data(result)},
      );
    } catch (error, stack) {
      if (_disposed) return;
      state = state.copyWith(
        slots: {...state.slots, slot: AsyncValue.error(error, stack)},
      );
    }
  }

  void _put(MealSlotState slot) {
    state = state.copyWith(
      slots: {...state.slots, slot.slot: AsyncValue.data(slot)},
    );
  }

  MealCard? get _currentMeal => state.slots[state.selected]?.valueOrNull?.meal;

  String _message(Object error) =>
      error is ApiException ? error.message : 'Das hat gerade nicht geklappt.';

  /// Replaces the selected meal with the next validated candidate.
  Future<MealRefreshStatus?> refreshMeal() async {
    final meal = _currentMeal;
    if (meal == null || meal.isDone || state.busy) return null;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      final result = await _repo.refresh(
        _workspace,
        meal.planId,
        expectedVariantId: meal.variantId,
      );
      if (_disposed) return null;
      _put(
        MealSlotState(
          slot: meal.slot,
          meal: result.meal,
          unavailableReason: null,
        ),
      );
      state = state.copyWith(busy: false);
      await _refreshDependents();
      return result.status;
    } catch (error) {
      if (_disposed) return null;
      state = state.copyWith(busy: false, actionError: _message(error));
      return null;
    }
  }

  /// Applies an edit. The caller decides one-time vs permanent (asked once).
  Future<MealEditResult?> editMeal({
    required List<MealEditChange> changes,
    required MealEditMode mode,
    bool confirmLimited = false,
  }) async {
    final meal = _currentMeal;
    if (meal == null || meal.isDone || state.busy) return null;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      final result = await _repo.edit(
        _workspace,
        meal.planId,
        mode: mode,
        changes: changes,
        expectedVariantId: meal.variantId,
        confirmLimited: confirmLimited,
      );
      if (_disposed) return null;
      final updated = result.meal;
      if (result.status == MealEditStatus.applied && updated != null) {
        _put(
          MealSlotState(
            slot: meal.slot,
            meal: updated,
            unavailableReason: null,
          ),
        );
      }
      state = state.copyWith(busy: false);
      if (result.status == MealEditStatus.applied) await _refreshDependents();
      return result;
    } catch (error) {
      if (_disposed) return null;
      state = state.copyWith(busy: false, actionError: _message(error));
      return null;
    }
  }

  /// Done: the existing atomic, idempotent completion. Afterwards the surface
  /// moves to the next slot of the day.
  Future<bool> markDone() async {
    final meal = _currentMeal;
    if (meal == null || meal.isDone || state.busy) return false;
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await ref
          .read(todayRepositoryProvider)
          .markMealDone(_workspace, meal.planId);
      if (_disposed) return false;
      final doneCard = await _reloadSlot(meal.slot);
      state = state.copyWith(busy: false);
      await _refreshDependents();
      final next = meal.slot.next;
      if (next != null && doneCard != null) await select(next);
      return true;
    } catch (error) {
      if (_disposed) return false;
      state = state.copyWith(busy: false, actionError: _message(error));
      return false;
    }
  }

  Future<MealSlotState?> _reloadSlot(MealSlotKind slot) async {
    try {
      final day = await _repo.fetchDay(_workspace, state.date);
      if (_disposed) return null;
      final fresh = day.slots.firstWhere((s) => s.slot == slot);
      _put(fresh);
      return fresh;
    } catch (_) {
      return null;
    }
  }

  /// Targeted cross-world refresh after a confirmed change: only resident
  /// controllers, never the legacy shopping list.
  Future<void> _refreshDependents() async {
    try {
      if (ref.exists(todayControllerProvider)) {
        await ref.read(todayControllerProvider.notifier).refresh();
      }
      if (ref.exists(inventoryControllerProvider)) {
        await ref.read(inventoryControllerProvider.notifier).refresh();
      }
      if (ref.exists(northstarShoppingControllerProvider)) {
        await ref.read(northstarShoppingControllerProvider.notifier).refresh();
      }
    } catch (_) {
      // Secondary refresh only: each controller surfaces its own error state.
    }
  }

  /// Swap candidates of one line of the CURRENT meal (never cached).
  Future<List<SwapCandidate>> swapCandidates(int position) async {
    final meal = _currentMeal;
    if (meal == null) return const [];
    return _repo.swapCandidates(_workspace, meal.planId, position);
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/api_exception.dart';
import '../../../auth/state/session_controller.dart';
import '../../../kitchen/state/inventory_controller.dart';
import '../../../shopping/state/northstar_shopping_controller.dart';
import '../../../today/data/today_repository.dart';
import '../../../today/state/today_controller.dart';
import '../data/northstar_meal_repository.dart';
import '../models/northstar_meal_models.dart';

/// How many days AFTER today the user can look - and plan - ahead. Mirrors the
/// backend's bound (`FUTURE_PLAN_DAYS`), which stays the authority: a date
/// beyond it is rejected server-side.
const int mealFuturePlanDays = 5;

/// The single source of truth of the Meal Surface (card AND fullscreen).
/// Fullscreen is only a layout; it reads exactly this state.
class NorthstarMealState {
  const NorthstarMealState({
    required this.today,
    required this.date,
    required this.selected,
    this.slots = const {},
    this.busy = false,
    this.actionError,
  });

  /// `YYYY-MM-DD` of the BUSINESS day. Starts as the device's local date and
  /// is replaced by the server's business day (APP_TIMEZONE) as soon as the
  /// horizon answered - the server is the authority on what "today" is.
  final String today;

  /// `YYYY-MM-DD` of the day shown (today or one of the next five days).
  final String date;
  final MealSlotKind selected;
  final Map<MealSlotKind, AsyncValue<MealSlotState>> slots;

  /// An Edit / Refresh / Done request is in flight (buttons disabled).
  final bool busy;
  final String? actionError;

  AsyncValue<MealSlotState>? get selectedSlot => slots[selected];

  /// The day shown is a future day: a Future Plan Preview.
  bool get isFutureDate => date.compareTo(today) > 0;

  /// The dates of the date selector: today and the next five days.
  List<String> get selectableDates => mealHorizonDates(today);

  NorthstarMealState copyWith({
    String? today,
    String? date,
    MealSlotKind? selected,
    Map<MealSlotKind, AsyncValue<MealSlotState>>? slots,
    bool? busy,
    String? actionError,
    bool clearActionError = false,
  }) => NorthstarMealState(
    today: today ?? this.today,
    date: date ?? this.date,
    selected: selected ?? this.selected,
    slots: slots ?? this.slots,
    busy: busy ?? this.busy,
    actionError: clearActionError ? null : (actionError ?? this.actionError),
  );
}

String formatMealDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Parses a `YYYY-MM-DD` calendar date as a UTC midnight (pure calendar
/// arithmetic - no time zone or DST can shift the day). `null` if malformed.
DateTime? parseMealDate(String iso) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(iso);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// [today] and the next [mealFuturePlanDays] calendar days as `YYYY-MM-DD`.
/// A malformed anchor yields just itself - never an invented calendar.
List<String> mealHorizonDates(String today) {
  final anchor = parseMealDate(today);
  if (anchor == null) return [today];
  return [
    for (var offset = 0; offset <= mealFuturePlanDays; offset++)
      formatMealDate(anchor.add(Duration(days: offset))),
  ];
}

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

typedef _DaySlots = Map<MealSlotKind, AsyncValue<MealSlotState>>;

class NorthstarMealController extends AutoDisposeNotifier<NorthstarMealState> {
  bool _disposed = false;

  /// Loaded days other than the one shown, so switching back and forth in the
  /// date selector is instant. Only a cache: every day is re-read from the
  /// backend when it is selected, and it is dropped after any change that can
  /// affect other days (a Meal Prep batch spans several).
  final Map<String, _DaySlots> _dayCache = {};

  /// Single flight of the horizon call.
  bool _horizonInFlight = false;

  @override
  NorthstarMealState build() {
    _disposed = false;
    _dayCache.clear();
    _horizonInFlight = false;
    ref.onDispose(() => _disposed = true);
    final now = ref.read(mealSurfaceClockProvider)();
    final today = formatMealDate(now);
    final initial = NorthstarMealState(
      today: today,
      date: today,
      selected: initialMealSlot(now),
    );
    Future.microtask(() async {
      await _bootstrap();
      await syncHorizon();
    });
    return initial;
  }

  String get _workspace => ref.read(activeWorkspaceIdProvider);
  NorthstarMealRepository get _repo =>
      ref.read(northstarMealRepositoryProvider);

  /// Writes [slots] for [date]: into the visible state when that day is still
  /// the one shown, otherwise into the cache (the user moved on meanwhile).
  void _storeDay(String date, _DaySlots Function(_DaySlots current) update) {
    if (state.date == date) {
      state = state.copyWith(slots: update(state.slots));
    } else {
      _dayCache[date] = update(_dayCache[date] ?? const {});
    }
  }

  Future<void> _bootstrap() async {
    // One read-only fetch of the day, then decide ONLY the selected slot.
    final date = state.date;
    final selected = state.selected;
    try {
      final day = await _repo.fetchDay(_workspace, date);
      if (_disposed) return;
      _storeDay(
        date,
        (_) => {
          for (final s in day.slots) s.slot: AsyncValue<MealSlotState>.data(s),
        },
      );
    } catch (error, stack) {
      if (_disposed) return;
      _storeDay(
        date,
        (current) => {
          ...current,
          selected: AsyncValue<MealSlotState>.error(error, stack),
        },
      );
      return;
    }
    if (state.date != date) return;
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

  /// Shows another day of the horizon (today .. today + 5). The day is
  /// re-read from the backend; a previously loaded copy is shown meanwhile.
  /// Ignored while an action is in flight and for a date outside the horizon.
  Future<void> selectDate(String date) async {
    if (date == state.date || state.busy) return;
    if (!state.selectableDates.contains(date)) return;
    _dayCache[state.date] = state.slots;
    state = state.copyWith(
      date: date,
      slots: _dayCache.remove(date) ?? const {},
      clearActionError: true,
    );
    await _bootstrap();
  }

  /// Makes sure the future days of the horizon are planned (ONE bounded,
  /// idempotent, deterministic backend call) and adopts the server's business
  /// day. Called once when the surface starts and again when the app returns
  /// to the foreground (the day may have changed).
  Future<void> syncHorizon() async {
    if (_horizonInFlight || _disposed) return;
    _horizonInFlight = true;
    try {
      final ensured = await _repo.ensureHorizon(_workspace);
      if (_disposed) return;
      await _adoptBusinessDay(ensured.horizon.today);
      if (_disposed) return;
      if (ensured.newlyPlanned > 0) {
        // Newly planned meals are new shopping demand.
        _dayCache.clear();
        await _refreshShopping();
      }
    } catch (_) {
      // Pre-planning is an optimisation of the date selector, not a
      // precondition: every day still loads - and reports its own failure -
      // when it is selected. Nothing is shown as planned that was not.
    } finally {
      _horizonInFlight = false;
    }
  }

  Future<void> _adoptBusinessDay(String serverToday) async {
    final previousToday = state.today;
    if (serverToday == previousToday) return;
    if (parseMealDate(serverToday) == null) return;
    final wasOnToday = state.date == previousToday;
    final stillSelectable = mealHorizonDates(serverToday).contains(state.date);
    _dayCache.clear();
    if (wasOnToday || !stillSelectable) {
      state = state.copyWith(
        today: serverToday,
        date: serverToday,
        slots: const {},
        clearActionError: true,
      );
      await _bootstrap();
    } else {
      state = state.copyWith(today: serverToday);
    }
  }

  Future<void> _ensure(MealSlotKind slot) async {
    final date = state.date;
    final existing = state.slots[slot]?.valueOrNull;
    if (existing?.meal != null) return;
    state = state.copyWith(
      slots: {...state.slots, slot: const AsyncValue<MealSlotState>.loading()},
    );
    try {
      final result = await _repo.ensureSlot(_workspace, date: date, slot: slot);
      if (_disposed) return;
      _storeDay(date, (current) => {...current, slot: AsyncValue.data(result)});
      if (result.meal != null && result.meal!.isFuture) {
        // A future meal that was just planned is new shopping demand.
        await _refreshShopping();
      }
    } catch (error, stack) {
      if (_disposed) return;
      _storeDay(
        date,
        (current) => {...current, slot: AsyncValue.error(error, stack)},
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

  /// Replaces the selected meal with the next validated candidate. Works for
  /// today and for a future day (the replacement is persisted server-side and
  /// the future shopping demand follows from it).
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
      // A Meal Prep batch spans several days: other days may have changed.
      _dayCache.clear();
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
        _dayCache.clear();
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
  /// moves to the next slot of the day. A FUTURE meal is a plan preview and
  /// cannot be completed yet.
  Future<bool> markDone() async {
    final meal = _currentMeal;
    if (meal == null || meal.isDone || meal.isFuture || state.busy) {
      return false;
    }
    state = state.copyWith(busy: true, clearActionError: true);
    try {
      await ref
          .read(todayRepositoryProvider)
          .markMealDone(_workspace, meal.planId);
      if (_disposed) return false;
      final doneCard = await _reloadSlot(meal.slot);
      _dayCache.clear();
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
    final date = state.date;
    try {
      final day = await _repo.fetchDay(_workspace, date);
      if (_disposed || state.date != date) return null;
      final fresh = day.slots.firstWhere((s) => s.slot == slot);
      _put(fresh);
      return fresh;
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshShopping() async {
    try {
      if (ref.exists(northstarShoppingControllerProvider)) {
        await ref.read(northstarShoppingControllerProvider.notifier).refresh();
      }
    } catch (_) {
      // Secondary refresh only: Shopping surfaces its own error state.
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

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../availability/data/availability_preferences.dart';
import '../../../availability/models/availability_models.dart';
import '../../../availability/state/availability_controller.dart';
import '../models/northstar_meal_models.dart';
import '../state/northstar_meal_controller.dart';

/// Where a recommended meal time comes from. The UI must never present one
/// basis as another (a slot default is never "calendar-optimised").
enum MealTimeBasis {
  /// A free window found between the user's real calendar events.
  calendar,

  /// No usable calendar data: only the typical window of the meal slot.
  slotDefault,

  /// Calendar data exists but nothing fits in the slot's window.
  noFreeWindow,

  /// Today's window for this slot is already over.
  windowPassed,
}

@immutable
class MealTimeRecommendation {
  const MealTimeRecommendation._({
    required this.basis,
    this.start,
    required this.windowStart,
    required this.windowEnd,
  });

  /// A concrete start time - ONLY for [MealTimeBasis.calendar].
  final DateTime? start;
  final MealTimeBasis basis;

  /// The slot's typical window (always known, deterministic).
  final DateTime windowStart;
  final DateTime windowEnd;

  @override
  bool operator ==(Object other) =>
      other is MealTimeRecommendation &&
      other.basis == basis &&
      other.start == start &&
      other.windowStart == windowStart &&
      other.windowEnd == windowEnd;

  @override
  int get hashCode => Object.hash(basis, start, windowStart, windowEnd);
}

/// The typical local window of a meal slot and the time inside it that suits
/// most people best. Deterministic, device-local, no AI.
@immutable
class MealSlotWindow {
  const MealSlotWindow(this.startMinute, this.endMinute, this.preferredMinute);

  /// Minutes after local midnight.
  final int startMinute;
  final int endMinute;
  final int preferredMinute;

  static const breakfast = MealSlotWindow(6 * 60 + 30, 10 * 60 + 30, 8 * 60);
  static const lunch = MealSlotWindow(11 * 60 + 30, 14 * 60 + 30, 12 * 60 + 30);
  static const dinner = MealSlotWindow(17 * 60 + 30, 21 * 60, 19 * 60);

  static MealSlotWindow of(MealSlotKind slot) => switch (slot) {
    MealSlotKind.breakfast => breakfast,
    MealSlotKind.lunch => lunch,
    MealSlotKind.dinner => dinner,
  };
}

/// Minutes reserved for eating on top of the cooking time.
const int kEatMinutes = 20;

/// Candidate start times are offered on this grid (no false precision).
const int kStartGridMinutes = 15;

/// Chooses a meal time from REAL signals - the slot, the current local time,
/// the cooking duration and (when available) the device calendar.
///
/// Pure and deterministic: the clock and the calendar facts are injected.
///
/// * [events] `null` means "no reliable calendar data" (feature off, no
///   permission, native failure): the result is an honest [MealTimeBasis
///   .slotDefault] - the slot's typical window, never a made-up exact time.
/// * With calendar data, every non-cancelled, non-free, non-all-day event
///   blocks time - confirmed busy AND tentative/unknown ones (an ambiguous
///   event is never assumed to be free). A start is only offered when the whole
///   block `[start, start + cook + eat)` is free.
/// * The offered start is the one closest to the slot's preferred time
///   (earliest on a tie); on the current day nothing before "now" is offered.
MealTimeRecommendation recommendMealTime({
  required MealSlotKind slot,
  required DateTime now,
  required DateTime onDate,
  required int? cookMinutes,
  required List<RawAvailabilityEventFact>? events,
}) {
  final day = DateTime(onDate.year, onDate.month, onDate.day);
  final window = MealSlotWindow.of(slot);
  DateTime at(int minute) => day.add(Duration(minutes: minute));
  final windowStart = at(window.startMinute);
  final windowEnd = at(window.endMinute);

  MealTimeRecommendation result(MealTimeBasis basis, [DateTime? start]) =>
      MealTimeRecommendation._(
        basis: basis,
        start: start,
        windowStart: windowStart,
        windowEnd: windowEnd,
      );

  final localNow = now.toLocal();
  final isToday = DateTime(localNow.year, localNow.month, localNow.day) == day;
  final need = Duration(
    minutes: ((cookMinutes ?? 0) + kEatMinutes).clamp(30, 12 * 60),
  );

  if (isToday && !localNow.isBefore(windowEnd.subtract(need))) {
    // Nothing of this slot's window is left for a meal of this length.
    return result(MealTimeBasis.windowPassed);
  }
  if (events == null) return result(MealTimeBasis.slotDefault);

  final blocking = <(DateTime, DateTime)>[
    for (final e in events)
      if (!e.isAllDay &&
          e.status != RawEventStatus.cancelled &&
          e.availability != RawEventAvailability.free &&
          !e.start.isAfter(e.end))
        (e.start.toLocal(), e.end.toLocal()),
  ];

  bool isFree(DateTime start) {
    final end = start.add(need);
    for (final (from, to) in blocking) {
      if (start.isBefore(to) && from.isBefore(end)) return false;
    }
    return true;
  }

  // First grid-aligned instant that is not in the past.
  var earliest = windowStart;
  if (isToday && localNow.isAfter(earliest)) {
    final minutes = localNow.difference(day).inMinutes;
    final aligned =
        ((minutes + kStartGridMinutes - 1) ~/ kStartGridMinutes) *
        kStartGridMinutes;
    earliest = at(aligned);
  }
  final latestStart = windowEnd.subtract(need);
  final preferred = at(window.preferredMinute);

  DateTime? best;
  var bestDistance = 1 << 30;
  for (
    var candidate = earliest;
    !candidate.isAfter(latestStart);
    candidate = candidate.add(const Duration(minutes: kStartGridMinutes))
  ) {
    if (!isFree(candidate)) continue;
    final distance = candidate.difference(preferred).inMinutes.abs();
    if (distance < bestDistance) {
      best = candidate;
      bestDistance = distance;
    }
  }
  return best == null
      ? result(MealTimeBasis.noFreeWindow)
      : result(MealTimeBasis.calendar, best);
}

String _two(int v) => v.toString().padLeft(2, '0');
String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// The one-line fact shown on the meal card. Each basis states exactly what it
/// is - a calendar-based time says so, a slot default never does.
String mealTimeFactText(MealTimeRecommendation? recommendation) {
  if (recommendation == null) return 'Empfohlene Zeit: wird berechnet';
  return switch (recommendation.basis) {
    MealTimeBasis.calendar =>
      'Empfohlene Zeit: ${_clock(recommendation.start!)} Uhr (nach deinem Kalender)',
    MealTimeBasis.slotDefault =>
      'Üblich: ${_clock(recommendation.windowStart)}–${_clock(recommendation.windowEnd)} Uhr',
    MealTimeBasis.noFreeWindow => 'Kein freier Zeitraum in deinem Kalender',
    MealTimeBasis.windowPassed =>
      'Das übliche Zeitfenster ist für heute vorbei',
  };
}

/// Calendar facts of one local day, or `null` when there is no RELIABLE
/// calendar data (feature disabled, permission missing, any native failure).
/// Check-only: it never shows a permission dialog and never throws. Raw event
/// titles/locations never reach this layer (the adapter strips them).
final mealCalendarEventsProvider = FutureProvider.autoDispose
    .family<List<RawAvailabilityEventFact>?, DateTime>((ref, day) async {
      try {
        if (!ref.read(availabilityPreferencesProvider).isEnabled) return null;
        final adapter = ref.read(calendarAvailabilityAdapterProvider);
        if (await adapter.checkPermission() !=
            AvailabilityPermissionState.granted) {
          return null;
        }
        final start = DateTime(day.year, day.month, day.day);
        return await adapter.eventsOverlapping(
          windowStart: start.toUtc(),
          windowEnd: start.add(const Duration(days: 1)).toUtc(),
        );
      } catch (_) {
        return null;
      }
    });

/// What identifies one recommendation: the slot, the day and the cook time.
@immutable
class MealTimeKey {
  const MealTimeKey(this.slot, this.date, this.cookMinutes);

  final MealSlotKind slot;

  /// `YYYY-MM-DD`.
  final String date;
  final int? cookMinutes;

  @override
  bool operator ==(Object other) =>
      other is MealTimeKey &&
      other.slot == slot &&
      other.date == date &&
      other.cookMinutes == cookMinutes;

  @override
  int get hashCode => Object.hash(slot, date, cookMinutes);
}

/// The recommended time of one meal - the single scheduling source of truth the
/// meal card reads.
final mealTimeRecommendationProvider = FutureProvider.autoDispose
    .family<MealTimeRecommendation, MealTimeKey>((ref, key) async {
      final day = DateTime.parse(key.date);
      final now = ref.read(mealSurfaceClockProvider)();
      final events = await ref.watch(mealCalendarEventsProvider(day).future);
      return recommendMealTime(
        slot: key.slot,
        now: now,
        onDate: day,
        cookMinutes: key.cookMinutes,
        events: events,
      );
    });

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/features/availability/data/calendar_availability_adapter.dart';
import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/scheduling/meal_time_recommender.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 6, h, m);

RawAvailabilityEventFact busy(
  DateTime from,
  DateTime to, {
  RawEventAvailability availability = RawEventAvailability.busy,
  RawEventStatus status = RawEventStatus.confirmed,
  bool allDay = false,
}) => RawAvailabilityEventFact(
  start: from.toUtc(),
  end: to.toUtc(),
  isAllDay: allDay,
  availability: availability,
  status: status,
);

MealTimeRecommendation recommend({
  MealSlotKind slot = MealSlotKind.lunch,
  DateTime? now,
  int? cook = 30,
  List<RawAvailabilityEventFact>? events = const [],
}) => recommendMealTime(
  slot: slot,
  now: now ?? DateTime(2026, 10, 5, 8), // the day before: nothing is "past"
  onDate: DateTime(2026, 10, 6),
  cookMinutes: cook,
  events: events,
);

class _Adapter implements CalendarAvailabilityAdapter {
  _Adapter({
    this.permission = AvailabilityPermissionState.granted,
    this.events = const [],
    this.fail = false,
  });

  final AvailabilityPermissionState permission;
  final List<RawAvailabilityEventFact> events;
  final bool fail;
  int queries = 0;

  @override
  Future<AvailabilityPermissionState> checkPermission() async => permission;

  @override
  Future<AvailabilityPermissionState> requestPermission() async => permission;

  @override
  Future<List<RawAvailabilityEventFact>> eventsOverlapping({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async {
    queries++;
    if (fail) throw StateError('native failure');
    return events;
  }

  @override
  Future<void> openAppSettings() async {}
}

Future<ProviderContainer> _container({
  required bool enabled,
  required _Adapter adapter,
}) async {
  SharedPreferences.setMockInitialValues({'availability_enabled_v1': enabled});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      calendarAvailabilityAdapterProvider.overrideWithValue(adapter),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 5, 8),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('with reliable calendar data', () {
    test('a free day recommends the slot\'s preferred time', () {
      final r = recommend(slot: MealSlotKind.lunch);
      expect(r.basis, MealTimeBasis.calendar);
      expect(r.start, at(12, 30));
      expect(recommend(slot: MealSlotKind.breakfast).start, at(8));
      expect(recommend(slot: MealSlotKind.dinner).start, at(19));
    });

    test(
      'a real free window between events is used, never an occupied period',
      () {
        final r = recommend(events: [busy(at(12), at(13, 30))]);
        // need = 30 min cooking + 20 min eating = 50 min; only 13:30 fits.
        expect(r.basis, MealTimeBasis.calendar);
        expect(r.start, at(13, 30));
      },
    );

    test(
      'the chosen block never overlaps any blocking event (exhaustive over slots)',
      () {
        final events = [busy(at(12, 10), at(12, 50)), busy(at(13, 40), at(14))];
        for (final slot in MealSlotKind.values) {
          final r = recommend(slot: slot, events: events);
          if (r.start == null) continue;
          final end = r.start!.add(const Duration(minutes: 50));
          for (final e in events) {
            final from = e.start.toLocal(), to = e.end.toLocal();
            expect(
              r.start!.isBefore(to) && from.isBefore(end),
              isFalse,
              reason: '$slot ${r.start} overlaps $from-$to',
            );
          }
        }
      },
    );

    test(
      'cooking duration participates: a longer recipe needs a longer free block',
      () {
        final events = [busy(at(12), at(13, 30))];
        expect(
          recommend(cook: 30, events: events).basis,
          MealTimeBasis.calendar,
        );
        // 90 min cooking + 20 = 110 min: 13:30-14:30 (60 min) no longer fits.
        expect(
          recommend(cook: 90, events: events).basis,
          MealTimeBasis.noFreeWindow,
        );
      },
    );

    test(
      'an unknown cook time asks only for the eating block (nothing invented)',
      () {
        expect(recommend(cook: null).start, at(12, 30));
        final tight = [busy(at(11, 30), at(13, 50))];
        // 30 min block (eating only): 13:50 does not sit on the 15-min grid; 14:00 does.
        expect(recommend(cook: null, events: tight).start, at(14));
      },
    );

    test('tentative / ambiguous events are NOT assumed free', () {
      final r = recommend(
        events: [
          busy(
            at(11, 30),
            at(14, 30),
            availability: RawEventAvailability.tentative,
            status: RawEventStatus.tentative,
          ),
        ],
      );
      expect(r.basis, MealTimeBasis.noFreeWindow);
      final unknown = recommend(
        events: [
          busy(
            at(11, 30),
            at(14, 30),
            availability: RawEventAvailability.unknown,
          ),
        ],
      );
      expect(unknown.basis, MealTimeBasis.noFreeWindow);
    });

    test('free, cancelled and all-day events do not block', () {
      final r = recommend(
        events: [
          busy(at(11, 30), at(14, 30), availability: RawEventAvailability.free),
          busy(at(11, 30), at(14, 30), status: RawEventStatus.cancelled),
          busy(at(0), at(23, 59), allDay: true),
        ],
      );
      expect(r.basis, MealTimeBasis.calendar);
      expect(r.start, at(12, 30));
    });

    test('a completely blocked window is reported as such, never as free', () {
      final r = recommend(events: [busy(at(11), at(15))]);
      expect(r.basis, MealTimeBasis.noFreeWindow);
      expect(r.start, isNull);
      expect(mealTimeFactText(r), 'Kein freier Zeitraum in deinem Kalender');
    });

    test(
      'on the current day nothing before "now" is offered (grid aligned)',
      () {
        final r = recommend(now: at(12, 41), events: const []);
        expect(r.basis, MealTimeBasis.calendar);
        expect(r.start, at(12, 45));
      },
    );

    test('the same inputs always give the same answer (deterministic)', () {
      final events = [busy(at(12), at(13))];
      expect(recommend(events: events), recommend(events: events));
    });
  });

  group('without reliable calendar data', () {
    test(
      'an honest slot default - a window, never an exact time, never "Kalender"',
      () {
        final r = recommend(events: null);
        expect(r.basis, MealTimeBasis.slotDefault);
        expect(r.start, isNull);
        final text = mealTimeFactText(r);
        expect(text, 'Üblich: 11:30–14:30 Uhr');
        expect(text.toLowerCase(), isNot(contains('kalender')));
        expect(
          mealTimeFactText(
            recommend(slot: MealSlotKind.breakfast, events: null),
          ),
          'Üblich: 06:30–10:30 Uhr',
        );
        expect(
          mealTimeFactText(recommend(slot: MealSlotKind.dinner, events: null)),
          'Üblich: 17:30–21:00 Uhr',
        );
      },
    );

    test(
      'a window that is over for today says so instead of recommending the past',
      () {
        final r = recommend(now: at(14, 20), events: null);
        expect(r.basis, MealTimeBasis.windowPassed);
        expect(
          mealTimeFactText(r),
          'Das übliche Zeitfenster ist für heute vorbei',
        );
      },
    );

    test('a calendar-based text states its basis', () {
      expect(
        mealTimeFactText(recommend()),
        'Empfohlene Zeit: 12:30 Uhr (nach deinem Kalender)',
      );
      expect(mealTimeFactText(null), 'Empfohlene Zeit: wird berechnet');
    });
  });

  group('calendar facts provider (on-device, check-only)', () {
    MealTimeKey key() =>
        const MealTimeKey(MealSlotKind.lunch, '2026-10-06', 30);

    test('enabled + granted: the real events decide the time', () async {
      final adapter = _Adapter(events: [busy(at(12), at(13, 30))]);
      final container = await _container(enabled: true, adapter: adapter);

      final r = await container.read(
        mealTimeRecommendationProvider(key()).future,
      );

      expect(adapter.queries, 1);
      expect(r.basis, MealTimeBasis.calendar);
      expect(r.start, at(13, 30));
    });

    test(
      'feature off: the calendar is never read, the default is honest',
      () async {
        final adapter = _Adapter(events: [busy(at(12), at(13, 30))]);
        final container = await _container(enabled: false, adapter: adapter);

        final r = await container.read(
          mealTimeRecommendationProvider(key()).future,
        );

        expect(adapter.queries, 0);
        expect(r.basis, MealTimeBasis.slotDefault);
      },
    );

    test('permission not granted: no read, honest default', () async {
      final adapter = _Adapter(permission: AvailabilityPermissionState.denied);
      final container = await _container(enabled: true, adapter: adapter);

      final r = await container.read(
        mealTimeRecommendationProvider(key()).future,
      );

      expect(adapter.queries, 0);
      expect(r.basis, MealTimeBasis.slotDefault);
    });

    test(
      'a native failure never throws and never fakes calendar data',
      () async {
        final adapter = _Adapter(fail: true);
        final container = await _container(enabled: true, adapter: adapter);

        final r = await container.read(
          mealTimeRecommendationProvider(key()).future,
        );

        expect(r.basis, MealTimeBasis.slotDefault);
      },
    );

    test(
      'missing SharedPreferences (unavailable storage) falls back instead of crashing',
      () async {
        final container = ProviderContainer(
          overrides: [
            calendarAvailabilityAdapterProvider.overrideWithValue(_Adapter()),
            mealSurfaceClockProvider.overrideWithValue(
              () => DateTime(2026, 10, 5, 8),
            ),
          ],
        );
        addTearDown(container.dispose);

        final r = await container.read(
          mealTimeRecommendationProvider(key()).future,
        );

        expect(r.basis, MealTimeBasis.slotDefault);
      },
    );
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/features/availability/data/calendar_availability_adapter.dart';
import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_analytics.dart';

/// SPEC-029A: `AvailabilityController` — the fail-open contract
/// `TodayController` relies on, the "never prompt from a check" contract,
/// and the "exactly one persisted preference" contract.
class _FakeCalendarAdapter implements CalendarAvailabilityAdapter {
  AvailabilityPermissionState permission = AvailabilityPermissionState.notDetermined;
  List<RawAvailabilityEventFact> events = const [];
  Object? throwOnEventsOverlapping;
  Object? throwOnCheckPermission;

  int checkPermissionCalls = 0;
  int requestPermissionCalls = 0;
  int eventsOverlappingCalls = 0;
  int openAppSettingsCalls = 0;

  @override
  Future<AvailabilityPermissionState> checkPermission() async {
    checkPermissionCalls++;
    if (throwOnCheckPermission != null) throw throwOnCheckPermission!;
    return permission;
  }

  @override
  Future<AvailabilityPermissionState> requestPermission() async {
    requestPermissionCalls++;
    return permission;
  }

  @override
  Future<List<RawAvailabilityEventFact>> eventsOverlapping({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async {
    eventsOverlappingCalls++;
    if (throwOnEventsOverlapping != null) throw throwOnEventsOverlapping!;
    return events;
  }

  @override
  Future<void> openAppSettings() async {
    openAppSettingsCalls++;
  }
}

Future<(ProviderContainer, _FakeCalendarAdapter, SharedPreferences)> _makeContainer() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final adapter = _FakeCalendarAdapter();
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    calendarAvailabilityAdapterProvider.overrideWithValue(adapter),
  ]);
  return (container, adapter, prefs);
}

void main() {
  tearDown(() => analytics = const NoOpAnalytics());

  test('disabled -> unknown, and never reads the device calendar', () async {
    final (container, adapter, _) = await _makeContainer();
    addTearDown(container.dispose);

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.unknown);
    expect(adapter.checkPermissionCalls, 0);
    expect(adapter.eventsOverlappingCalls, 0);
  });

  test('enabled but permission missing -> unknown, and never prompts', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.denied;

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.unknown);
    // `build()` (Profile's own live status) and `computeAvailabilityForToday()`
    // each do their own CHECK-ONLY permission read — both legitimate,
    // neither ever prompts.
    expect(adapter.checkPermissionCalls, greaterThanOrEqualTo(1));
    expect(adapter.requestPermissionCalls, 0,
        reason: 'a Today fetch must NEVER show the OS permission dialog');
    expect(adapter.eventsOverlappingCalls, 0);
  });

  test('permission granted + a confirmed busy event -> busy', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.granted;
    final now = DateTime.now().toUtc();
    adapter.events = [
      RawAvailabilityEventFact(
        start: now.subtract(const Duration(minutes: 10)),
        end: now.add(const Duration(minutes: 10)),
        isAllDay: false,
        availability: RawEventAvailability.busy,
        status: RawEventStatus.confirmed,
      ),
    ];

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.busy);
  });

  test('permission granted + nothing overlapping now -> free', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.granted;
    adapter.events = const [];

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.free);
  });

  test('native failure while reading events -> unknown (fail open)', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.granted;
    adapter.throwOnEventsOverlapping = Exception('native channel exploded');

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.unknown);
  });

  test('native failure while checking permission -> unknown (fail open)', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.throwOnCheckPermission = Exception('channel unavailable');

    final result = await container
        .read(availabilityControllerProvider.notifier)
        .computeAvailabilityForToday();

    expect(result, AvailabilityState.unknown);
  });

  test('connect() prompts exactly once and fires the permission-prompted/granted events', () async {
    final fakeAnalytics = FakeAnalytics();
    analytics = fakeAnalytics;
    final (container, adapter, _) = await _makeContainer();
    addTearDown(container.dispose);
    adapter.permission = AvailabilityPermissionState.granted;

    await container.read(availabilityControllerProvider.notifier).connect();

    expect(adapter.requestPermissionCalls, 1);
    expect(fakeAnalytics.captured.map((e) => e.name), [
      'availability_permission_prompted',
      'availability_permission_granted',
    ]);
    // Never any of the derived value or event content.
    for (final event in fakeAnalytics.captured) {
      expect(event.properties, isEmpty);
    }
  });

  test('disconnect() clears ONLY the enabled preference — never touches OS permission', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.granted;

    await container.read(availabilityControllerProvider.notifier).disconnect();

    expect(prefs.getBool('availability_enabled_v1'), false);
    expect(adapter.requestPermissionCalls, 0);
    // Only one preference key exists at all — proves no busy/free/unknown
    // value, event time, or any calendar fact was ever persisted.
    expect(prefs.getKeys(), {'availability_enabled_v1'});
  });

  test('no availability value or event fact is ever persisted to SharedPreferences', () async {
    final (container, adapter, prefs) = await _makeContainer();
    addTearDown(container.dispose);
    await prefs.setBool('availability_enabled_v1', true);
    adapter.permission = AvailabilityPermissionState.granted;
    final now = DateTime.now().toUtc();
    adapter.events = [
      RawAvailabilityEventFact(
        start: now.subtract(const Duration(minutes: 5)),
        end: now.add(const Duration(minutes: 5)),
        isAllDay: false,
        availability: RawEventAvailability.busy,
        status: RawEventStatus.confirmed,
      ),
    ];

    await container.read(availabilityControllerProvider.notifier).computeAvailabilityForToday();

    expect(prefs.getKeys(), {'availability_enabled_v1'});
  });
}

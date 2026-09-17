import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/availability/data/platform_calendar_availability_adapter.dart';
import 'package:savvy/features/availability/models/availability_models.dart';

/// SPEC-029A: privacy-boundary regression tests for the native-channel
/// adapter — the ONE place raw channel data is turned into
/// [RawAvailabilityEventFact]s. `RawAvailabilityEventFact` has exactly 5
/// fields (start/end/isAllDay/availability/status) and the Dart type
/// system already makes it structurally impossible for anything else to
/// survive this parse — these tests prove the adapter behaves correctly
/// (and never crashes) even when a hypothetical native implementation
/// sends MORE than the documented, allowed keys, or sends something
/// malformed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('polaware/availability');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('eventsOverlapping only ever reads the 5 documented keys, even if more are present', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        expect(call.method, 'eventsOverlapping');
        return [
          {
            'startMillis': 1000,
            'endMillis': 2000,
            'allDay': false,
            'availability': 'busy',
            'status': 'confirmed',
            // Forbidden extras a hypothetical future native change might
            // accidentally add — must never surface as a field on the
            // returned RawAvailabilityEventFact (the type system already
            // guarantees this; this test proves the parse doesn't choke on
            // their presence either).
            'title': 'Geheimes Meeting',
            'location': 'Büro 4',
            'organizer': 'chef@example.com',
            'calendarId': 'cal-123',
            'eventId': 'evt-456',
          },
        ];
      },
    );

    final adapter = PlatformCalendarAvailabilityAdapter(channel: channel);
    final facts = await adapter.eventsOverlapping(
      windowStart: DateTime.utc(2026, 1, 1),
      windowEnd: DateTime.utc(2026, 1, 2),
    );

    expect(facts, hasLength(1));
    final fact = facts.single;
    expect(fact.start, DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true));
    expect(fact.end, DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true));
    expect(fact.isAllDay, isFalse);
    expect(fact.availability, RawEventAvailability.busy);
    expect(fact.status, RawEventStatus.confirmed);
    // RawAvailabilityEventFact has exactly these 5 fields — there is no
    // getter this test (or any caller) could even use to read the
    // forbidden 'title'/'location'/'organizer'/'calendarId'/'eventId'
    // values above; they were dropped at this boundary.
  });

  test('a malformed native entry is skipped, never crashes the batch', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => [
        {'startMillis': 1000, 'endMillis': 2000, 'allDay': false, 'availability': 'busy', 'status': 'confirmed'},
        {'startMillis': 'not-a-number', 'endMillis': 2000}, // malformed
        'not even a map', // malformed
        {'startMillis': 3000, 'endMillis': 4000, 'allDay': true, 'availability': 'free', 'status': 'confirmed'},
      ],
    );

    final adapter = PlatformCalendarAvailabilityAdapter(channel: channel);
    final facts = await adapter.eventsOverlapping(
      windowStart: DateTime.utc(2026, 1, 1),
      windowEnd: DateTime.utc(2026, 1, 2),
    );

    expect(facts, hasLength(2));
  });

  test('unrecognized availability/status/permission strings fall back to a safe unknown value', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        if (call.method == 'checkPermission') return 'some_future_os_value_we_dont_know';
        return [
          {'startMillis': 1000, 'endMillis': 2000, 'allDay': false, 'availability': 'a_new_os_value', 'status': 'a_new_os_value'},
        ];
      },
    );

    final adapter = PlatformCalendarAvailabilityAdapter(channel: channel);
    final permission = await adapter.checkPermission();
    expect(permission, AvailabilityPermissionState.unavailable);

    final facts = await adapter.eventsOverlapping(
      windowStart: DateTime.utc(2026, 1, 1),
      windowEnd: DateTime.utc(2026, 1, 2),
    );
    expect(facts.single.availability, RawEventAvailability.unknown);
    expect(facts.single.status, RawEventStatus.unknown);
  });

  test('a channel exception on checkPermission/requestPermission resolves to unavailable, never throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'boom'),
    );

    final adapter = PlatformCalendarAvailabilityAdapter(channel: channel);
    expect(await adapter.checkPermission(), AvailabilityPermissionState.unavailable);
    expect(await adapter.requestPermission(), AvailabilityPermissionState.unavailable);
  });
}

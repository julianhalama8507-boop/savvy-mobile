import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/availability/data/availability_sanitizer.dart';
import 'package:savvy/features/availability/models/availability_models.dart';

/// SPEC-029A: `classifyAvailability` is the ONLY place "is the viewer busy
/// right now" is decided — pure, deterministic, zero I/O. Every case below
/// injects its own `now` rather than reading a real clock, exactly as the
/// architecture freeze requires.
void main() {
  final now = DateTime.utc(2026, 9, 16, 14, 0, 0);

  RawAvailabilityEventFact timed({
    required Duration startOffset,
    required Duration endOffset,
    bool isAllDay = false,
    RawEventAvailability availability = RawEventAvailability.busy,
    RawEventStatus status = RawEventStatus.confirmed,
  }) =>
      RawAvailabilityEventFact(
        start: now.add(startOffset),
        end: now.add(endOffset),
        isAllDay: isAllDay,
        availability: availability,
        status: status,
      );

  test('confirmed timed busy overlap -> busy', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('confirmed timed unavailable overlap -> busy', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          availability: RawEventAvailability.unavailable,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('explicitly free overlap -> free (no other blocker)', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          availability: RawEventAvailability.free,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.free);
  });

  test('cancelled overlap -> ignored (free)', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          status: RawEventStatus.cancelled,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.free);
  });

  test('all-day event -> ignored even though it "overlaps" -> free', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -6),
          endOffset: const Duration(hours: 18),
          isAllDay: true,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.free);
  });

  test('tentative-only overlap -> unknown', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          status: RawEventStatus.tentative,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.unknown);
  });

  test('ambiguous/unsupported availability on a confirmed event -> unknown', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          availability: RawEventAvailability.unknown,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.unknown);
  });

  test('busy beats ambiguous when both are present', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: const Duration(hours: 1),
          status: RawEventStatus.tentative,
        ),
        timed(
          startOffset: const Duration(minutes: -30),
          endOffset: const Duration(minutes: 30),
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('event ending exactly now -> not busy (half-open interval)', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: const Duration(hours: -1),
          endOffset: Duration.zero,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.free);
  });

  test('event beginning exactly now -> busy (half-open interval)', () {
    final result = classifyAvailability(
      events: [
        timed(
          startOffset: Duration.zero,
          endOffset: const Duration(hours: 1),
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('overlapping duplicate busy events -> still busy', () {
    final result = classifyAvailability(
      events: [
        timed(startOffset: const Duration(hours: -1), endOffset: const Duration(hours: 1)),
        timed(startOffset: const Duration(hours: -1), endOffset: const Duration(hours: 1)),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('malformed interval (start after end) -> safe fallback (unknown)', () {
    final result = classifyAvailability(
      events: [
        RawAvailabilityEventFact(
          start: now.add(const Duration(hours: 1)),
          end: now.subtract(const Duration(hours: 1)),
          isAllDay: false,
          availability: RawEventAvailability.busy,
          status: RawEventStatus.confirmed,
        ),
      ],
      now: now,
    );
    expect(result, AvailabilityState.unknown);
  });

  test('malformed interval never overrides a genuine busy verdict', () {
    final result = classifyAvailability(
      events: [
        RawAvailabilityEventFact(
          start: now.add(const Duration(hours: 1)),
          end: now.subtract(const Duration(hours: 1)),
          isAllDay: false,
          availability: RawEventAvailability.busy,
          status: RawEventStatus.confirmed,
        ),
        timed(startOffset: const Duration(hours: -1), endOffset: const Duration(hours: 1)),
      ],
      now: now,
    );
    expect(result, AvailabilityState.busy);
  });

  test('no events at all, read succeeded -> free', () {
    final result = classifyAvailability(events: const [], now: now);
    expect(result, AvailabilityState.free);
  });

  test('event spanning midnight, currently in progress -> busy', () {
    final midnightNow = DateTime.utc(2026, 9, 17, 0, 30);
    final event = RawAvailabilityEventFact(
      start: DateTime.utc(2026, 9, 16, 22, 0),
      end: DateTime.utc(2026, 9, 17, 2, 0),
      isAllDay: false,
      availability: RawEventAvailability.busy,
      status: RawEventStatus.confirmed,
    );
    expect(classifyAvailability(events: [event], now: midnightNow), AvailabilityState.busy);
  });

  test('DST boundary: instants compare correctly regardless of local wall-clock shift', () {
    // A UTC instant comparison must never depend on any local DST rule —
    // these are plain UTC DateTimes, so this is really just confirming no
    // local-time conversion sneaks into the classification path.
    final dstNow = DateTime.utc(2026, 3, 29, 1, 30); // around a EU DST transition
    final event = RawAvailabilityEventFact(
      start: DateTime.utc(2026, 3, 29, 1, 0),
      end: DateTime.utc(2026, 3, 29, 3, 0),
      isAllDay: false,
      availability: RawEventAvailability.busy,
      status: RawEventStatus.confirmed,
    );
    expect(classifyAvailability(events: [event], now: dstNow), AvailabilityState.busy);
  });

  test('classification is a pure function of its inputs — repeat calls agree', () {
    final events = [
      timed(startOffset: const Duration(hours: -1), endOffset: const Duration(hours: 1)),
    ];
    final first = classifyAvailability(events: events, now: now);
    final second = classifyAvailability(events: events, now: now);
    expect(first, second);
    expect(first, AvailabilityState.busy);
  });
}

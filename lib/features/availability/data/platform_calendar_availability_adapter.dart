import 'package:flutter/services.dart';

import '../models/availability_models.dart';
import 'calendar_availability_adapter.dart';

/// SPEC-029A: the ONLY file in this app that talks to native calendar code.
///
/// Backed by a first-party `MethodChannel` (NOT a third-party plugin — see
/// the SPEC's Phase 1 stop-gate: `device_calendar_plus` 0.8.0's own
/// `PermissionService` unconditionally requires `WRITE_CALENDAR` to be
/// DECLARED in the manifest just to check status, and has no representable
/// "read-only granted" tier at all, which fails this app's hard
/// no-`WRITE_CALENDAR`-ever invariant). The Android/iOS sides of this
/// channel (`MainActivity.kt`/`AppDelegate.swift`) expose read-only
/// primitives ONLY — no create/update/delete method exists natively either.
///
/// Every timestamp crossing this channel is UTC epoch milliseconds — never
/// a local wall-clock string — so DST/timezone handling is entirely a
/// matter of comparing instants (see `availability_sanitizer.dart`), never
/// of interpreting a local time string on either side of the channel.
class PlatformCalendarAvailabilityAdapter implements CalendarAvailabilityAdapter {
  PlatformCalendarAvailabilityAdapter({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'polaware/availability';

  final MethodChannel _channel;

  @override
  Future<AvailabilityPermissionState> checkPermission() async {
    try {
      final status = await _channel.invokeMethod<String>('checkPermission');
      return _parsePermissionState(status);
    } catch (_) {
      // Fail open: a channel/native failure is never a permission *answer*
      // — never distinguished from "not determined" by any caller (see
      // `AvailabilityPermissionState.unavailable`'s doc comment).
      return AvailabilityPermissionState.unavailable;
    }
  }

  @override
  Future<AvailabilityPermissionState> requestPermission() async {
    try {
      final status = await _channel.invokeMethod<String>('requestPermission');
      return _parsePermissionState(status);
    } catch (_) {
      return AvailabilityPermissionState.unavailable;
    }
  }

  @override
  Future<List<RawAvailabilityEventFact>> eventsOverlapping({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async {
    final raw = await _channel.invokeMethod<List<Object?>>(
      'eventsOverlapping',
      {
        'windowStartMillis': windowStart.toUtc().millisecondsSinceEpoch,
        'windowEndMillis': windowEnd.toUtc().millisecondsSinceEpoch,
      },
    );
    if (raw == null) return const [];

    final facts = <RawAvailabilityEventFact>[];
    for (final entry in raw) {
      // A single malformed native entry must not take down the whole
      // batch — skip it (the sanitizer's own malformed-interval handling
      // covers a bad-but-parseable interval; this covers a bad-but-
      // unparseable native map, which never even becomes a
      // [RawAvailabilityEventFact]).
      if (entry is! Map) continue;
      final map = entry;
      final startMillis = map['startMillis'];
      final endMillis = map['endMillis'];
      if (startMillis is! int || endMillis is! int) continue;

      facts.add(
        RawAvailabilityEventFact(
          start: DateTime.fromMillisecondsSinceEpoch(startMillis, isUtc: true),
          end: DateTime.fromMillisecondsSinceEpoch(endMillis, isUtc: true),
          isAllDay: map['allDay'] == true,
          availability: _parseAvailability(map['availability']),
          status: _parseStatus(map['status']),
        ),
      );
    }
    return facts;
  }

  @override
  Future<void> openAppSettings() async {
    try {
      await _channel.invokeMethod<void>('openAppSettings');
    } catch (_) {
      // Best-effort only — never block/crash the caller over a settings
      // deep link failing to open.
    }
  }

  static AvailabilityPermissionState _parsePermissionState(String? raw) => switch (raw) {
        'granted' => AvailabilityPermissionState.granted,
        'denied' => AvailabilityPermissionState.denied,
        'restricted' => AvailabilityPermissionState.restricted,
        'notDetermined' => AvailabilityPermissionState.notDetermined,
        _ => AvailabilityPermissionState.unavailable,
      };

  static RawEventAvailability _parseAvailability(Object? raw) => switch (raw) {
        'busy' => RawEventAvailability.busy,
        'free' => RawEventAvailability.free,
        'tentative' => RawEventAvailability.tentative,
        'unavailable' => RawEventAvailability.unavailable,
        _ => RawEventAvailability.unknown,
      };

  static RawEventStatus _parseStatus(Object? raw) => switch (raw) {
        'confirmed' => RawEventStatus.confirmed,
        'tentative' => RawEventStatus.tentative,
        'cancelled' => RawEventStatus.cancelled,
        _ => RawEventStatus.unknown,
      };
}

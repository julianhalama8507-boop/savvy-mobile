import '../models/availability_models.dart';

/// SPEC-029A: the ONE boundary between "raw device calendar" and the rest
/// of this app.
///
/// This is the ONLY interface feature code (and `availability_sanitizer.dart`)
/// is ever allowed to depend on. Its ONLY concrete implementation
/// (`platform_calendar_availability_adapter.dart`) is the ONLY file in this
/// entire app allowed to talk to a native calendar API/plugin — mirrors the
/// existing `barcode_scanner_view.dart` isolation pattern for
/// `mobile_scanner`. No `create`/`update`/`delete` method exists anywhere on
/// this interface, on purpose: V1 is READ ONLY, with no calendar write
/// capability at any layer.
abstract class CalendarAvailabilityAdapter {
  /// Current permission status — NEVER shows an OS dialog. Safe to call
  /// from anywhere, including a Today fetch (see `availability_controller.dart`).
  Future<AvailabilityPermissionState> checkPermission();

  /// Shows the OS permission dialog exactly once (a no-op returning the
  /// current status if already resolved) — ONLY ever called from an
  /// explicit user "Connect calendar" action (see
  /// `availability_profile_section.dart`). NEVER called from a Today fetch,
  /// app startup, or any background/retry path.
  Future<AvailabilityPermissionState> requestPermission();

  /// Every non-cancelled-by-the-OS event whose raw start/end interval
  /// intersects `[windowStart, windowEnd]` (both UTC), already stripped to
  /// [RawAvailabilityEventFact] — start/end/all-day/availability/status
  /// ONLY. Never a title, location, attendee, organizer, calendar name,
  /// account/provider name, or any id. Returns an empty list (never
  /// throws for "no calendars") when nothing is found; throws only for a
  /// genuine native/plugin failure, which every caller must treat as
  /// "unknown" (fail open) — see `availability_controller.dart`.
  Future<List<RawAvailabilityEventFact>> eventsOverlapping({
    required DateTime windowStart,
    required DateTime windowEnd,
  });

  /// Opens this app's OS settings page (for a denied/permanently-denied
  /// reconnect path) — never a generic settings bridge, this method exists
  /// for exactly this one purpose.
  Future<void> openAppSettings();
}

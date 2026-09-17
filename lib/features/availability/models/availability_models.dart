/// SPEC-029A: Availability Foundation — privacy-minimal types only.
///
/// Nothing in this file (or anywhere downstream of it) ever carries an
/// event title, description, location, attendee, organizer, calendar name,
/// account/provider name, or raw event/calendar id. See
/// `calendar_availability_adapter.dart`'s doc comment for the exact
/// boundary this enforces.
library;

/// The ONLY availability fact POLAWARE's backend is ever allowed to learn
/// (and then only [busy], and only when CONFIDENT — see
/// `availability_controller.dart`). [free] and [unknown] both stay
/// device-local and are never sent anywhere.
enum AvailabilityState { busy, free, unknown }

/// Current OS calendar permission status, as this app understands it.
/// Deliberately platform-neutral — [restricted] covers iOS's "restricted by
/// parental controls / MDM" outcome, which has no Android equivalent and is
/// simply never produced there.
enum AvailabilityPermissionState {
  /// Never asked, or the OS reports "can still ask" (Android) / the user
  /// has not yet responded (iOS).
  notDetermined,
  granted,

  /// The user said no. On Android this covers BOTH "can ask again" and
  /// "permanently denied" — see the native adapter's doc comment for why
  /// V1 does not need Android's finer permanently-denied distinction.
  denied,

  /// iOS only: access is restricted by parental controls / an MDM profile,
  /// not by a user choice — there is nothing to "request" here, only a
  /// truthful "unavailable" state to show.
  restricted,

  /// The native bridge itself is unavailable/failed in a way that isn't a
  /// permission answer at all (e.g. platform channel exception). Always
  /// treated identically to [denied]/[notDetermined] by callers — fail
  /// open, never a distinct UI promise.
  unavailable,
}

/// Raw (but already field-stripped) event availability, as the OS reports
/// it. `unknown` covers both a genuinely unsupported/absent value and any
/// value this app does not recognize — never guessed into `busy`/`free`.
enum RawEventAvailability { busy, free, tentative, unavailable, unknown }

/// Raw (but already field-stripped) event status, as the OS reports it.
enum RawEventStatus { confirmed, tentative, cancelled, unknown }

/// The ONLY shape a calendar event ever takes once it crosses the native
/// adapter boundary (see `calendar_availability_adapter.dart`). Carries
/// exactly the fields `availability_sanitizer.dart` needs to classify
/// whether "now" is busy — nothing else. [start]/[end] are always UTC
/// instants (see the platform adapter's doc comment for why: it sidesteps
/// local-DST wall-clock ambiguity entirely, matching how EventKit/
/// CalendarProvider both already store timed events as UTC-comparable
/// instants).
class RawAvailabilityEventFact {
  const RawAvailabilityEventFact({
    required this.start,
    required this.end,
    required this.isAllDay,
    required this.availability,
    required this.status,
  });

  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final RawEventAvailability availability;
  final RawEventStatus status;
}

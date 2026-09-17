import '../models/availability_models.dart';

/// SPEC-029A: the ONLY place "is the viewer busy right now" is decided.
///
/// Pure Dart, zero I/O: no plugin/MethodChannel/network/storage/analytics
/// call, and no internal clock read — [now] is always caller-injected, so
/// this function is fully deterministic and unit-testable without a real
/// calendar or device.
///
/// Classification (see the SPEC's architecture freeze for the exact rule
/// this implements):
///  1. cancelled -> ignored entirely.
///  2. explicitly free -> ignored entirely.
///  3. all-day -> ignored entirely (an informational all-day event is not
///     evidence the viewer is unavailable right now).
///  4. confirmed + explicitly busy/unavailable, overlapping now -> a vote
///     for [AvailabilityState.busy].
///  5. anything else that overlaps now (tentative, unsupported/ambiguous
///     availability, non-confirmed status) -> a vote for "ambiguous".
///
/// Aggregate: ANY busy vote wins outright (-> [AvailabilityState.busy]).
/// Otherwise, any ambiguous vote OR any structurally malformed event
/// (`start` after `end` — see below) means we cannot confidently claim
/// "free", so the result is [AvailabilityState.unknown]. Only a clean read
/// with no busy/ambiguous/malformed event at all resolves to
/// [AvailabilityState.free].
///
/// Overlap uses half-open interval semantics: `start <= now < end` — an
/// event ending exactly now is already over (not busy); an event
/// beginning exactly now has already started (busy). [now] and every
/// event's [RawAvailabilityEventFact.start]/[RawAvailabilityEventFact.end]
/// must already be the same UTC-instant representation (see
/// `RawAvailabilityEventFact`'s doc comment) — this function only ever
/// compares [DateTime]s, so a genuine midnight-crossing or DST-boundary
/// event is handled correctly for free, with no special-casing needed
/// here.
AvailabilityState classifyAvailability({
  required List<RawAvailabilityEventFact> events,
  required DateTime now,
}) {
  var hasBusy = false;
  var hasAmbiguous = false;
  var hasMalformed = false;

  for (final event in events) {
    if (event.isAllDay) continue;

    // Structurally impossible interval (e.g. a corrupted/mis-parsed
    // record) — never trust it enough to ignore it silently; skip it from
    // classification but remember it happened (see aggregate rule above).
    if (event.start.isAfter(event.end)) {
      hasMalformed = true;
      continue;
    }

    final overlapsNow = !event.start.isAfter(now) && now.isBefore(event.end);
    if (!overlapsNow) continue;

    if (event.status == RawEventStatus.cancelled) continue;
    if (event.availability == RawEventAvailability.free) continue;

    final isConfirmedBusy = event.status == RawEventStatus.confirmed &&
        (event.availability == RawEventAvailability.busy ||
            event.availability == RawEventAvailability.unavailable);

    if (isConfirmedBusy) {
      hasBusy = true;
    } else {
      hasAmbiguous = true;
    }
  }

  if (hasBusy) return AvailabilityState.busy;
  if (hasAmbiguous || hasMalformed) return AvailabilityState.unknown;
  return AvailabilityState.free;
}

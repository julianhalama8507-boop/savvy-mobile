import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../data/availability_preferences.dart';
import '../data/availability_sanitizer.dart';
import '../data/calendar_availability_adapter.dart';
import '../data/platform_calendar_availability_adapter.dart';
import '../models/availability_models.dart';

/// The one, app-wide [CalendarAvailabilityAdapter] instance — override with
/// a fake in tests (never a real `MethodChannel` call from `flutter test`).
final calendarAvailabilityAdapterProvider = Provider<CalendarAvailabilityAdapter>(
  (ref) => PlatformCalendarAvailabilityAdapter(),
);

/// Profile-screen-facing state only. [enabled] mirrors
/// `AvailabilityPreferences` (the one persisted preference); [permission]
/// is always freshly read from the OS — NEVER persisted (see the
/// architecture freeze's "LOCAL STORAGE" section).
class AvailabilityUiState {
  const AvailabilityUiState({required this.enabled, required this.permission});

  final bool enabled;
  final AvailabilityPermissionState permission;

  AvailabilityUiState copyWith({
    bool? enabled,
    AvailabilityPermissionState? permission,
  }) =>
      AvailabilityUiState(
        enabled: enabled ?? this.enabled,
        permission: permission ?? this.permission,
      );
}

/// SPEC-029A: owns the Profile "Availability" section's connect/disconnect
/// state AND is the sole entry point `TodayController` uses to obtain a
/// CONFIDENT-only busy signal (see [computeAvailabilityForToday]). NOT
/// `autoDispose` — mirrors `SessionController`'s "one instance for the app
/// session" shape, since connect/disconnect state is meaningful across
/// screens, not scoped to one screen visit.
class AvailabilityController extends AsyncNotifier<AvailabilityUiState> {
  @override
  Future<AvailabilityUiState> build() async {
    final enabled = ref.watch(availabilityPreferencesProvider).isEnabled;
    // CHECK-ONLY — building this provider (e.g. Profile screen mount) must
    // never itself show an OS permission dialog.
    final permission = enabled
        ? await ref.watch(calendarAvailabilityAdapterProvider).checkPermission()
        : AvailabilityPermissionState.notDetermined;
    return AvailabilityUiState(enabled: enabled, permission: permission);
  }

  /// Re-reads live permission status (e.g. Profile screen resumed after the
  /// user came back from OS settings) — CHECK-ONLY, never prompts.
  Future<void> refreshStatus() async {
    state = const AsyncLoading<AvailabilityUiState>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  /// The ONLY path that ever shows the OS permission dialog — called ONLY
  /// from an explicit "Connect calendar" tap, AFTER the value-explanation
  /// copy has already been shown (see `availability_profile_section.dart`).
  /// Never called from onboarding, app startup, Today, or any
  /// background/retry path.
  Future<void> connect() async {
    analytics.capture(const AvailabilityPermissionPrompted());
    await ref.read(availabilityPreferencesProvider).setEnabled(true);
    final result = await ref.read(calendarAvailabilityAdapterProvider).requestPermission();
    analytics.capture(
      result == AvailabilityPermissionState.granted
          ? const AvailabilityPermissionGranted()
          : const AvailabilityPermissionDenied(),
    );
    state = AsyncData(AvailabilityUiState(enabled: true, permission: result));
  }

  /// Disables POLAWARE's OWN use of the calendar. Never touches, revokes,
  /// or claims to revoke the OS-level grant, and never deletes/changes any
  /// calendar data — see the architecture freeze's "Disconnect" rule.
  Future<void> disconnect() async {
    await ref.read(availabilityPreferencesProvider).setEnabled(false);
    analytics.capture(const AvailabilityDisconnected());
    final permission = await ref.read(calendarAvailabilityAdapterProvider).checkPermission();
    state = AsyncData(AvailabilityUiState(enabled: false, permission: permission));
  }

  /// Best-effort reconnect path for a denied/permanently-denied user —
  /// never a promise this app can force a grant.
  Future<void> openSettings() =>
      ref.read(calendarAvailabilityAdapterProvider).openAppSettings();

  /// SPEC-029A: the ONLY entry point `TodayController` calls. CHECK-ONLY —
  /// never shows the OS permission dialog (hard rule: "Today load must
  /// never trigger a permission dialog"). Fails open to
  /// [AvailabilityState.unknown] for every non-confident outcome: feature
  /// disabled, permission not granted, or any native/read failure — never
  /// rethrows, so a calendar failure can never block or error the Today
  /// screen itself.
  Future<AvailabilityState> computeAvailabilityForToday() async {
    // The ENTIRE body is one fail-open boundary — see this method's own
    // doc comment: literally any failure here (preferences unavailable,
    // permission check failure, native/plugin exception, malformed
    // result) must resolve to `unknown`, never propagate to
    // `TodayController`.
    try {
      final prefs = ref.read(availabilityPreferencesProvider);
      if (!prefs.isEnabled) return AvailabilityState.unknown;

      final adapter = ref.read(calendarAvailabilityAdapterProvider);
      final permission = await adapter.checkPermission();
      if (permission != AvailabilityPermissionState.granted) {
        return AvailabilityState.unknown;
      }

      final now = DateTime.now().toUtc();
      // A generous, explicitly documented, fixed query window — NOT a
      // guess about any event's duration (see the architecture freeze's
      // "do not fabricate duration" rule, which applies to POLAWARE's own
      // ranking, not to this purely mechanical fetch bound). Wide enough
      // to safely catch an in-progress overnight/midnight-crossing event;
      // the actual "does this overlap now" decision is made by the pure
      // sanitizer below, never by this window.
      final events = await adapter.eventsOverlapping(
        windowStart: now.subtract(const Duration(hours: 48)),
        windowEnd: now.add(const Duration(hours: 1)),
      );
      return classifyAvailability(events: events, now: now);
    } catch (_) {
      return AvailabilityState.unknown;
    }
  }
}

final availabilityControllerProvider =
    AsyncNotifierProvider<AvailabilityController, AvailabilityUiState>(
        AvailabilityController.new);

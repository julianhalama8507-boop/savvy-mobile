import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/local_storage.dart';

/// SPEC-029A: the ONE and ONLY piece of availability-related state this app
/// is allowed to persist — see the architecture freeze's "LOCAL STORAGE"
/// section. Explicitly NOT the busy/free/unknown value itself, not an
/// event time, not an event/calendar id, not a calendar/provider name —
/// just "did the user turn this feature on". Mirrors
/// `OnboardingLocalCache`'s exact established shape (sync `SharedPreferences`
/// reads, pre-warmed in `main()`).
class AvailabilityPreferences {
  const AvailabilityPreferences(this._prefs);

  final SharedPreferences _prefs;

  static const _enabledKey = 'availability_enabled_v1';

  bool get isEnabled => _prefs.getBool(_enabledKey) ?? false;

  Future<void> setEnabled(bool enabled) => _prefs.setBool(_enabledKey, enabled);
}

final availabilityPreferencesProvider = Provider<AvailabilityPreferences>(
  (ref) => AvailabilityPreferences(ref.watch(sharedPreferencesProvider)),
);

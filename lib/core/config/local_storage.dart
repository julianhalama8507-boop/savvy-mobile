import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SPEC-011B Phase 2.
///
/// `SharedPreferences.getInstance()` is async, but nothing that reads local
/// UX-cache state (see `OnboardingLocalCache`) should have to be async
/// itself just for that. So the instance is resolved exactly once, before
/// `runApp`, and handed in here — every consumer reads it synchronously.
///
/// [main] overrides this with the real instance via `ProviderScope.overrides`.
/// The throwing default makes a missing override a loud, immediate crash in
/// development rather than a silently-empty cache in production.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
    'sharedPreferencesProvider must be overridden in main() with a real '
    'SharedPreferences instance before runApp().',
  );
});

import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';

/// SPEC-029A: the standard override for any test whose container builds
/// `todayControllerProvider` — `TodayController.build()`/`refresh()` now
/// call `AvailabilityController.computeAvailabilityForToday()` on every
/// fetch (check-only, never prompts — see that method's doc comment), and
/// the REAL controller reads `SharedPreferences` via
/// `availabilityPreferencesProvider`. Tests that don't otherwise provide a
/// `SharedPreferences` instance would crash on
/// `sharedPreferencesProvider`'s throwing default, so every such test
/// overrides `availabilityControllerProvider` with this fixed,
/// always-`unknown`, no-I/O fake instead.
///
/// Usage:
/// ```dart
/// ProviderContainer(overrides: [
///   todayRepositoryProvider.overrideWithValue(repo),
///   availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
///   // ...the test's other overrides
/// ]);
/// ```
class FakeAvailabilityController extends AvailabilityController {
  @override
  Future<AvailabilityUiState> build() async => const AvailabilityUiState(
        enabled: false,
        permission: AvailabilityPermissionState.notDetermined,
      );

  @override
  Future<AvailabilityState> computeAvailabilityForToday() async => AvailabilityState.unknown;
}

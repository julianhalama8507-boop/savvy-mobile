import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/cross_world_refresh.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

class _CountingToday extends TodayController {
  static int refreshes = 0;

  @override
  Future<TodayResponse> build() async => throw StateError('never built');

  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

final _probe = Provider<Ref>((ref) => ref);

void main() {
  setUp(() => _CountingToday.refreshes = 0);

  test(
    'refreshes only resident controllers (a closed screen is not woken)',
    () async {
      final container = ProviderContainer(
        overrides: [todayControllerProvider.overrideWith(_CountingToday.new)],
      );
      addTearDown(container.dispose);
      final ref = container.read(_probe);

      // Neither Today nor Inventory is resident: nothing is created/refreshed.
      await refreshAfterShoppingFinish(ref);
      expect(_CountingToday.refreshes, 0);
      expect(container.exists(inventoryControllerProvider), isFalse);
      expect(container.exists(todayControllerProvider), isFalse);
    },
  );

  test('refreshes Today once it is resident', () async {
    final container = ProviderContainer(
      overrides: [todayControllerProvider.overrideWith(_CountingToday.new)],
    );
    addTearDown(container.dispose);
    container.listen(todayControllerProvider, (_, _) {});
    final ref = container.read(_probe);

    await refreshAfterShoppingFinish(ref);
    expect(_CountingToday.refreshes, 1);
    expect(container.exists(inventoryControllerProvider), isFalse);

    await refreshAfterCommand(ref, CommandIntentType.markMealDone);
    expect(_CountingToday.refreshes, 2);

    await refreshAfterCommand(ref, CommandIntentType.unsupported);
    expect(_CountingToday.refreshes, 2);
  });
}

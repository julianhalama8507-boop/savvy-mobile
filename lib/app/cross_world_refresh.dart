import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/commands/models/command_models.dart';
import '../features/kitchen/state/inventory_controller.dart';
import '../features/meals/northstar/state/northstar_meal_controller.dart';
import '../features/today/state/today_controller.dart';

/// Targeted cross-world refreshes for the Northstar flows.
///
/// Deliberately NOT [syncAllDomains]: that helper also refreshes the legacy
/// Shopping list, which the Northstar surfaces must never touch. Only
/// controllers that are currently resident are refreshed (`ref.exists`), so a
/// refresh never spins up a screen nobody has opened.

Future<void> _refreshToday(Ref ref) async {
  if (ref.exists(todayControllerProvider)) {
    await ref.read(todayControllerProvider.notifier).refresh();
  }
}

Future<void> _refreshMealSurface(Ref ref) async {
  if (ref.exists(northstarMealControllerProvider)) {
    await ref.read(northstarMealControllerProvider.notifier).retry();
  }
}

Future<void> _refreshInventory(Ref ref) async {
  if (ref.exists(inventoryControllerProvider)) {
    await ref.read(inventoryControllerProvider.notifier).refresh();
  }
}

/// A confirmed shopping trip changed Inventory and Needs: the caller
/// refreshes the projection itself; this refreshes Today and Inventory.
Future<void> refreshAfterShoppingFinish(Ref ref) async {
  await Future.wait([_refreshToday(ref), _refreshInventory(ref)]);
}

/// Refreshes exactly what an executed command can have changed.
Future<void> refreshAfterCommand(Ref ref, CommandIntentType intent) async {
  switch (intent) {
    case CommandIntentType.markMealDone:
    case CommandIntentType.changeMeal:
    case CommandIntentType.rejectRecipe:
    case CommandIntentType.replaceIngredient:
      // These change the concrete meal: the Dashboard meal surface re-reads
      // the day from the backend (it is the canonical source of the variant).
      await Future.wait([_refreshToday(ref), _refreshMealSurface(ref)]);
    case CommandIntentType.setPreference:
      await _refreshToday(ref);
    case CommandIntentType.correctInventory:
      await Future.wait([_refreshToday(ref), _refreshInventory(ref)]);
    case CommandIntentType.logSnack:
      await _refreshToday(ref);
    case CommandIntentType.addShoppingItem:
    case CommandIntentType.removeShoppingItem:
      // The Northstar shopping controller re-reads its projection itself;
      // Today's shopping tile reads the same controller.
      await _refreshToday(ref);
    case CommandIntentType.unsupported:
      break;
  }
}

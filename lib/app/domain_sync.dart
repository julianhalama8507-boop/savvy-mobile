import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/finance/state/finance_controller.dart';
import '../features/household/state/household_controller.dart';
import '../features/kitchen/state/inventory_controller.dart';
import '../features/shopping/state/northstar_shopping_controller.dart';
import '../features/shopping/state/shopping_controller.dart';
import '../features/today/state/today_controller.dart';

/// Principle 3 — every action updates the whole system synchronously.
///
/// Whenever an item is consumed, discarded, bought, edited or re-assigned,
/// the mutating controller calls [syncAllDomains] so Today, Kitchen,
/// Shopping, Finance and the household state re-fetch their payloads
/// together. The first four screens live inside the root [IndexedStack], so
/// every controller is alive and picks up the refresh immediately.
///
/// Each `refresh()` uses `copyWithPrevious`, keeping the last good data on
/// screen while the new payload streams in — no spinner flash, no dummy data.
///
/// SPEC-005 adds the household controller: member balances change when a WG
/// settlement is booked, so leaving it out would let the Haushalt screen
/// show stale numbers right after a payment.
Future<void> syncAllDomains(Ref ref) async {
  await Future.wait<void>([
    ref.read(todayControllerProvider.notifier).refresh(),
    ref.read(inventoryControllerProvider.notifier).refresh(),
    // Legacy Shopping list: `autoDispose`, and read by exactly one live UI
    // (the purchase line edit sheet's "matches your list" pills; the legacy
    // ShoppingScreen has no entry point anymore). `.notifier` on a provider
    // nobody listens to would CREATE it (one build) and then refresh it (a
    // second build): four GETs (`/prioritized` + `/plan`, twice) for state no
    // widget reads. So only a resident controller is refreshed. A consumer that
    // opens later builds fresh data itself, and the legacy flows that mutate
    // through the controller (Quick Add, apply-plan, reserve profiles) call
    // this from inside it, i.e. while it exists.
    if (ref.exists(shoppingControllerProvider))
      ref.read(shoppingControllerProvider.notifier).refresh(),
    ref.read(financeControllerProvider.notifier).refresh(),
    ref.read(householdControllerProvider.notifier).refresh(),
    // Single truth: the Northstar Shopping projection (what the World Card
    // shows) converges together with Inventory / purchases / meals. Only a
    // resident controller is refreshed - nothing is spun up for it.
    if (ref.exists(northstarShoppingControllerProvider))
      ref.read(northstarShoppingControllerProvider.notifier).refresh(),
  ]);
}

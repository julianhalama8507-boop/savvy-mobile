import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../kitchen/data/inventory_repository.dart';

/// How many REAL inventory items the user's active workspace holds, read from
/// the canonical inventory API (never from a local draft or checkbox state).
///
/// This is the single fact that gates the end of onboarding: the Inventory
/// step may only be left, and onboarding may only be completed, once this is
/// at least [kMinimumOnboardingInventoryItems]. A failed read surfaces as an
/// error (the user stays on the step with a retry) - it is never guessed.
final onboardingInventoryCountProvider = FutureProvider.autoDispose<int>((
  ref,
) async {
  final items = await ref
      .watch(inventoryRepositoryProvider)
      .fetchInventory(ref.watch(activeWorkspaceIdProvider));
  return items.length;
});

const int kMinimumOnboardingInventoryItems = 1;

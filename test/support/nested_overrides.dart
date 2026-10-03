import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:savvy/features/auth/state/session_controller.dart'
    show activeUserIdProvider;
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/calories/state/calories_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/state/inventory_controller.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

class _PendingInventory extends InventoryController {
  @override
  Future<KitchenData> build() => Completer<KitchenData>().future;
}

class _PendingLogs extends CaloriesLogController {
  @override
  Future<List<CalorieLogEntry>> build() =>
      Completer<List<CalorieLogEntry>>().future;
}

class _PendingHousehold extends HouseholdController {
  @override
  Future<Household> build() => Completer<Household>().future;
}

class _PendingToday extends TodayController {
  @override
  Future<TodayResponse> build() => Completer<TodayResponse>().future;
}

/// Lets a test open the real nested Nutrition / Kitchen routes without any
/// network: every controller they watch stays in a never-completing loading
/// state, which is enough to assert navigation. The caller supplies its own
/// `activeWorkspaceIdProvider` override.
List<Override> nestedScreenOverrides({
  bool kitchen = true,
  bool nutrition = true,
  bool includeToday = false,
}) => [
  activeUserIdProvider.overrideWithValue(1),
  if (kitchen) ...[
    inventoryControllerProvider.overrideWith(_PendingInventory.new),
    householdControllerProvider.overrideWith(_PendingHousehold.new),
  ],
  if (nutrition) caloriesLogControllerProvider.overrideWith(_PendingLogs.new),
  if (includeToday) todayControllerProvider.overrideWith(_PendingToday.new),
];

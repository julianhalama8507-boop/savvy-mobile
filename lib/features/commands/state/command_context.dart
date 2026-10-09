import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../meals/northstar/state/northstar_meal_controller.dart';
import '../../today/state/today_controller.dart';
import '../models/command_models.dart';

/// Trusted UI context for a command, derived from screen state only.
///
/// The focused meal is the concrete meal currently shown on the Food card
/// (its plan id, straight from the Meal Surface state - the same truth the
/// user is looking at), falling back to the backend's own planned-focus meal;
/// it is sent only while Food is the active World Card. No shopping need is
/// focused by the UI itself (`focused_shopping_need_id` is only ever set by an
/// Undo that addresses the exact Need it created).
final commandContextProvider = Provider.autoDispose<CommandContext>((ref) {
  final tab = ref.watch(selectedTabProvider);
  final surface = switch (tab) {
    SavvyTab.dashboard => CommandSurface.dashboard,
    SavvyTab.shopping => CommandSurface.shopping,
    SavvyTab.finance => CommandSurface.finance,
  };
  String? mealId;
  if (tab == SavvyTab.dashboard) {
    mealId = ref.watch(
      northstarMealControllerProvider.select(
        (state) => state.selectedSlot?.valueOrNull?.meal?.planId,
      ),
    );
    if (mealId == null || mealId.isEmpty) {
      final focused =
          ref.watch(todayControllerProvider).valueOrNull?.plannedFocus?.mealId;
      mealId = (focused != null && focused.isNotEmpty) ? focused : null;
    }
  }
  return CommandContext(surface: surface, focusedMealPlanItemId: mealId);
});

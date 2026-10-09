import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../today/state/today_controller.dart';
import '../models/northstar_shopping_models.dart';
import 'northstar_shopping_controller.dart';

/// `true` when Today's planned meal reports missing ingredients while the
/// Shopping projection (already loaded) contains no needs at all.
///
/// That is a domain inconsistency between two backend views of the same
/// household. It is exposed here so it can be tested and reported - the UI
/// must NOT hide it by inventing shopping rows or by suppressing the Today
/// signal. [projection] is `null` while Shopping has not loaded; an unknown
/// state is never reported as a mismatch.
bool shoppingContradictsToday({
  required List<String> missingIngredientNames,
  required NorthstarShoppingProjection? projection,
}) =>
    missingIngredientNames.isNotEmpty &&
    projection != null &&
    projection.items.isEmpty;

/// Live form of [shoppingContradictsToday], fed from the two resident
/// controllers. Nothing renders from it yet; it is the seam Prompt B / the
/// backend owner uses to assert the contract.
final shoppingTodayMismatchProvider = Provider.autoDispose<bool>((ref) {
  final missing = ref.watch(
    todayControllerProvider.select(
      (today) =>
          today.valueOrNull?.plannedFocus?.missingIngredientNames ??
          const <String>[],
    ),
  );
  final projection = ref.watch(
    northstarShoppingControllerProvider.select(
      (state) => state.projection.valueOrNull,
    ),
  );
  return shoppingContradictsToday(
    missingIngredientNames: missing,
    projection: projection,
  );
});

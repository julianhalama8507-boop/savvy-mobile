import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../auth/state/session_controller.dart';
import '../data/today_repository.dart';
import '../models/today_models.dart';

/// State controller for the Today (North Star) screen.
///
/// Owns the async lifecycle of the `TodayResponse` and the "Magic Tap":
/// after every mutation the whole payload is re-fetched so calories,
/// inventory tiles and budget stay synchronous with the backend
/// (Principle 3: every action updates the whole system).
class TodayController extends AutoDisposeAsyncNotifier<TodayResponse> {
  @override
  Future<TodayResponse> build() {
    return ref.watch(todayRepositoryProvider).fetchToday(ref.watch(activeWorkspaceIdProvider));
  }

  /// Re-fetches the Today payload (pull-to-refresh, retry, cross-domain sync).
  Future<void> refresh() async {
    state = const AsyncLoading<TodayResponse>().copyWithPrevious(state);
    state = await AsyncValue.guard(
      () =>
          ref.read(todayRepositoryProvider).fetchToday(ref.read(activeWorkspaceIdProvider)),
    );
  }

  /// The Magic Tap: `POST /meals/{ws}/{plan_id}/done`, then a full
  /// cross-domain refresh — the tap consumes inventory and debits the
  /// budget, so Kitchen, Shopping and Finance must resync (Principle 3).
  ///
  /// Returns the backend result so the UI can celebrate with the logged kcal.
  /// Throws [ApiException] on failure — the caller shows the error snackbar.
  Future<MagicTapResult> markDone(int planId) async {
    final result = await ref
        .read(todayRepositoryProvider)
        .markMealDone(ref.read(activeWorkspaceIdProvider), planId);
    await syncAllDomains(ref);
    return result;
  }

  /// Skips the pending slot, then refreshes all domains (the shopping plan
  /// depends on which meals remain planned).
  Future<void> skip(int planId) async {
    await ref
        .read(todayRepositoryProvider)
        .skipMeal(ref.read(activeWorkspaceIdProvider), planId);
    await syncAllDomains(ref);
  }

  /// Rerolls the recommendation to the next-best recipe, then refreshes all
  /// domains (missing ingredients of the new recipe change the shopping plan).
  Future<void> reroll(int planId) async {
    await ref
        .read(todayRepositoryProvider)
        .rerollMeal(ref.read(activeWorkspaceIdProvider), planId);
    await syncAllDomains(ref);
  }
}

final todayControllerProvider =
    AsyncNotifierProvider.autoDispose<TodayController, TodayResponse>(
        TodayController.new);

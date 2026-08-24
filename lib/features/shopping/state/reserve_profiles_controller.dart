import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../data/shopping_repository.dart';
import '../models/shopping_models.dart';

/// SPEC-017C — owns the workspace's `ReserveProfile` list for
/// `ReserveProfilesScreen`, independently of the Shopping list/plan state
/// [ShoppingController] already owns (deliberately NOT folded into that
/// controller: a profile-list refresh must not force a full Shopping-list
/// re-fetch, and vice versa).
///
/// Same `activeWorkspaceIdProvider`-watching pattern
/// [ShoppingController.build] already uses: `AutoDisposeAsyncNotifier`
/// watching the active workspace means a workspace switch tears this
/// provider down and rebuilds it from scratch — no manual reset code, and
/// no risk of a previous workspace's profiles remaining visible while a
/// new one is selected.
class ReserveProfilesController
    extends AutoDisposeAsyncNotifier<List<ReserveProfile>> {
  @override
  Future<List<ReserveProfile>> build() async {
    final repo = ref.watch(shoppingRepositoryProvider);
    final workspaceId = ref.watch(activeWorkspaceIdProvider);
    return repo.fetchReserveProfiles(workspaceId);
  }

  Future<void> refresh() async {
    state = const AsyncLoading<List<ReserveProfile>>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }
}

final reserveProfilesControllerProvider = AsyncNotifierProvider.autoDispose<
    ReserveProfilesController, List<ReserveProfile>>(
  ReserveProfilesController.new,
);

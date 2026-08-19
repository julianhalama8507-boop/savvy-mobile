import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../data/household_repository.dart';
import '../models/household_models.dart';

/// Owns the household/WG state (SPEC-005 Goal 1).
///
/// Deliberately **not** `autoDispose`: the Kitchen and Shopping screens read
/// it on every rebuild to render owner badges, and letting it die between
/// tab switches would re-fetch the member list constantly.
class HouseholdController extends AsyncNotifier<Household> {
  @override
  Future<Household> build() async {
    return ref
        .watch(householdRepositoryProvider)
        .fetchHousehold(ref.read(activeWorkspaceIdProvider));
  }

  Future<void> refresh() async {
    state = const AsyncLoading<Household>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  Future<void> setMode(HouseholdMode mode) async {
    final updated = await ref
        .read(householdRepositoryProvider)
        .setMode(ref.read(activeWorkspaceIdProvider), mode);
    // The endpoint returns the full new household, so we adopt it directly
    // instead of firing a second GET.
    state = AsyncData(updated);
  }

  Future<void> addMember(String name, {int? linkUserId}) async {
    await ref
        .read(householdRepositoryProvider)
        .addMember(ref.read(activeWorkspaceIdProvider), name: name, linkUserId: linkUserId);
    await refresh();
  }

  Future<void> renameMember(String memberId, String name) async {
    await ref
        .read(householdRepositoryProvider)
        .updateMember(ref.read(activeWorkspaceIdProvider), memberId, name: name);
    await refresh();
  }

  Future<void> setMemberActive(String memberId, bool isActive) async {
    await ref
        .read(householdRepositoryProvider)
        .updateMember(ref.read(activeWorkspaceIdProvider), memberId, isActive: isActive);
    await refresh();
  }
}

final householdControllerProvider =
    AsyncNotifierProvider<HouseholdController, Household>(
        HouseholdController.new);

/// Synchronous, never-failing view of the household for widgets that only
/// need "are we a WG and who is who" while rendering a list.
///
/// Falls back to a solo household while loading or on error, so a badge can
/// never crash a tile — the real error surface is the Household screen.
final householdSnapshotProvider = Provider<Household>((ref) {
  return ref.watch(householdControllerProvider).valueOrNull ??
      Household.soloFallback(
        ref.watch(activeWorkspaceIdProvider),
        ref.watch(activeUserIdProvider),
      );
});

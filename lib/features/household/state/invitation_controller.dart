import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../data/household_repository.dart';
import '../models/household_models.dart';

/// Owns the current workspace's invitation list (SPEC-014A) — owner-only
/// create/revoke, plus the list itself for a minimal management UI.
///
/// `autoDispose`: unlike [HouseholdController], nobody needs this kept
/// alive between screens — it's only relevant while the invite-management
/// UI is actually open.
class InvitationsController extends AutoDisposeAsyncNotifier<List<Invitation>> {
  @override
  Future<List<Invitation>> build() {
    return ref
        .watch(householdRepositoryProvider)
        .listInvitations(ref.watch(activeWorkspaceIdProvider));
  }

  Future<void> refresh() async {
    state = const AsyncLoading<List<Invitation>>().copyWithPrevious(state);
    state = await AsyncValue.guard(build);
  }

  /// Creates a new invitation and returns it (the raw token is only ever
  /// available in this return value — the caller must show/share it now).
  Future<InvitationCreateResult> createInvitation() async {
    final result = await ref
        .read(householdRepositoryProvider)
        .createInvitation(ref.read(activeWorkspaceIdProvider));
    await refresh();
    return result;
  }

  Future<void> revokeInvitation(String invitationId) async {
    await ref
        .read(householdRepositoryProvider)
        .revokeInvitation(ref.read(activeWorkspaceIdProvider), invitationId);
    await refresh();
  }
}

final invitationsControllerProvider =
    AutoDisposeAsyncNotifierProvider<InvitationsController, List<Invitation>>(
        InvitationsController.new);

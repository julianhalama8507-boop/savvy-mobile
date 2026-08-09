import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../data/onboarding_local_cache.dart';
import '../data/onboarding_repository.dart';
import '../models/onboarding_models.dart';

/// The single source of truth for the mandatory-onboarding router guard.
///
/// [AppGate] watches this. `false` (or still loading) keeps the user on
/// [OnboardingScreen]; `true` reveals [RootShell]. Nothing else in the app
/// should read `has_completed_onboarding` directly — go through this
/// provider so the gate and the funnel never disagree.
class OnboardingStatusController extends AsyncNotifier<bool> {
  /// Asks the backend on app start. The flag is persisted server-side
  /// (`users.has_completed_onboarding`), so a user who already finished the
  /// funnel must not be trapped in it again after a restart.
  ///
  /// A failure here propagates as [AsyncError] — [AppGate] renders the
  /// error state with its retry CTA rather than silently assuming "not
  /// onboarded" and wiping the user back into the funnel.
  @override
  Future<bool> build() async {
    final status = await ref
        .read(onboardingRepositoryProvider)
        .fetchStatus(ref.read(activeWorkspaceIdProvider));
    return status.hasCompletedOnboarding;
  }

  /// Re-checks the backend flag (used by the gate's retry CTA).
  Future<void> refresh() async {
    state = const AsyncLoading<bool>().copyWithPrevious(state);
    state = await AsyncValue.guard(() async {
      final status = await ref
          .read(onboardingRepositoryProvider)
          .fetchStatus(ref.read(activeWorkspaceIdProvider));
      return status.hasCompletedOnboarding;
    });
  }

  /// Submits the compiled [OnboardingDraft] and, on success, flips the gate
  /// so [AppGate] swaps to the dashboard with the Magic Transition.
  /// Rethrows [ApiException] on failure so the last onboarding step can show
  /// an inline error instead of silently losing the user's answers.
  Future<void> complete(OnboardingDraft draft) async {
    final status = await ref
        .read(onboardingRepositoryProvider)
        .completeOnboarding(ref.read(activeWorkspaceIdProvider), draft);
    state = AsyncData(status.hasCompletedOnboarding);
  }

  /// Dev-only "Test-Reset": wipes backend state and re-traps the user in
  /// onboarding. Also clears the local resume cache (SPEC-011B Phase 2) —
  /// QA re-running the funnel from scratch must actually land on Step 1,
  /// not silently resume from wherever the last run left off.
  Future<void> resetForDev() async {
    await ref
        .read(onboardingRepositoryProvider)
        .resetDevState(ref.read(activeWorkspaceIdProvider));
    await ref.read(onboardingLocalCacheProvider).clear();
    state = const AsyncData(false);
  }
}

final onboardingStatusProvider =
    AsyncNotifierProvider<OnboardingStatusController, bool>(
        OnboardingStatusController.new);

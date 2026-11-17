import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../data/onboarding_local_cache.dart';
import '../data/onboarding_repository.dart';

/// The single source of truth for the mandatory-onboarding router guard.
///
/// [AppGate] watches this. `false` (or still loading) keeps the user on
/// [PremiumOnboardingScreen]; `true` reveals [RootShell]. Nothing else in the app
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
  ///
  /// Deliberately `ref.read`, not `ref.watch`, on [activeWorkspaceIdProvider]:
  /// `has_completed_onboarding` is keyed by `user_id` server-side
  /// (`savvy/domain/onboarding/models.py`), not by workspace — the
  /// `{workspace_id}` path segment is kept only for backward-compatible URL
  /// shape and doesn't affect the result. Reacting to a workspace switch
  /// here would refetch a value that cannot have changed, and worse, could
  /// spuriously re-run [AppGate]'s onboarding/dashboard gate for no reason.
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

  /// Calls the bodyless completion endpoint and, on success, flips the
  /// gate so [AppGate] swaps to the dashboard with the Magic Transition.
  ///
  /// SPEC-011C: no draft is sent — every canonical record it used to bundle
  /// (body profile, dietary profile, confirmed nutrition baseline, budget)
  /// is by this point already persisted via its own dedicated endpoint
  /// (see `OnboardingFlowController._persistCurrentStepIfNeeded` and
  /// `.confirmBaseline`). The backend verifies those records exist and
  /// 422s with a precise `missing_steps` list otherwise — this rethrows
  /// [ApiException] on failure so the Ready step can show that inline
  /// instead of silently losing the user's progress or pretending success.
  Future<void> complete(String workspaceId) async {
    final status = await ref
        .read(onboardingRepositoryProvider)
        .completeOnboarding(workspaceId);
    // SPEC-028: fired only when the backend itself confirms completion —
    // never speculatively on a bare non-throwing call. Onboarding answers/
    // profile values are never attached.
    if (status.hasCompletedOnboarding) {
      analytics.capture(const OnboardingCompleted());
    }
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
      OnboardingStatusController.new,
    );

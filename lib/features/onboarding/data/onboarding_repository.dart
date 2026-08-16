import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/onboarding_models.dart';

/// Repository for the onboarding gate/completion endpoints, as implemented
/// by `savvy/domain/onboarding/router.py` (mounted directly on the app —
/// no `/api/v1` prefix; see `AppConfig.apiBaseUrl`'s doc comment):
///
///  * `GET  /onboarding/{workspace_id}`            — current gate status
///  * `POST /onboarding/{workspace_id}/complete`   — final submit
///  * `POST /dev/{workspace_id}/reset-state`       — dev-only reset
///
/// SPEC-011C: `completeOnboarding` previously sent the entire
/// `OnboardingDraft` as the request body. The real backend endpoint
/// declares no request-body parameter at all — it deliberately does NOT
/// treat a client payload as the source of truth, and instead checks that
/// the canonical records (body profile, dietary profile, confirmed
/// nutrition baseline, budget) already exist, each persisted by its own
/// dedicated endpoint before this is ever called (see
/// `OnboardingPrerequisitesRepository` and
/// `FinanceRepository.updateBudget`). This call is now a plain, bodyless
/// POST — sending a body it silently discards would only invite the next
/// engineer to assume it does something it never did.
///
/// There is no `/onboarding/{workspace_id}/invite` route on the current
/// backend (`savvy/domain/onboarding/router.py` has no `invite` endpoint)
/// — that call was already dead against the real API before this SPEC and
/// remains out of scope here; SPEC-011C only covers the Auth → Onboarding
/// → Dashboard path, not household invites.
class OnboardingRepository {
  const OnboardingRepository(this._client);

  final ApiClient _client;

  Future<OnboardingStatus> fetchStatus(String workspaceId) async {
    final json = await _client.getObject('/onboarding/$workspaceId');
    return OnboardingStatus.fromJson(json);
  }

  /// Marks onboarding complete. Callers must ensure every canonical
  /// prerequisite (body profile, dietary profile, confirmed nutrition
  /// baseline, budget) has already been persisted via its own endpoint —
  /// this call only verifies that server-side and 422s with a precise
  /// `missing_steps` list otherwise; it never accepts a payload as a
  /// substitute.
  Future<OnboardingStatus> completeOnboarding(String workspaceId) async {
    final json = await _client.postObject('/onboarding/$workspaceId/complete');
    if (json.containsKey('has_completed_onboarding')) {
      return OnboardingStatus.fromJson(json);
    }
    return const OnboardingStatus(hasCompletedOnboarding: true);
  }

  /// Development-only: resets backend state and un-flips onboarding so QA
  /// can re-run the funnel from scratch.
  Future<void> resetDevState(String workspaceId) async {
    await _client.postObject('/dev/$workspaceId/reset-state');
  }

  /// `POST /onboarding/{workspace_id}/invite` — kept for call-site
  /// compatibility with `OnboardingFlowController.generateInvite()` /
  /// `SyncStep`, but this route does not exist on the current backend
  /// (`savvy/domain/onboarding/router.py` declares no `invite` endpoint).
  /// It already 404s today and that failure is already caught and
  /// swallowed by the caller (Sync is explicitly optional in the funnel).
  /// SPEC-011C's scope is the Auth → Onboarding → Dashboard completion
  /// path, which does not require an invite link — fixing this dead route
  /// is a genuine, separate remaining blocker, reported at the end of this
  /// response, not silently patched over here.
  Future<String> generateInviteLink(String workspaceId) async {
    final json = await _client.postObject('/onboarding/$workspaceId/invite');
    return json['invite_url'] as String? ?? '';
  }
}

final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => OnboardingRepository(ref.watch(apiClientProvider)),
);

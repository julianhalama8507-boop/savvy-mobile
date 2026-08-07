import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/onboarding_models.dart';

/// Repository for the "VVS-Diamant" onboarding funnel.
///
/// Endpoints, as implemented by `savvy/api/v1/routers/onboarding.py` and
/// `.../routers/dev.py` (all mounted under `/api/v1`, which is already part
/// of [AppConfig.apiBaseUrl]):
///  * `GET  /onboarding/{workspace_id}`            — current gate status
///  * `POST /onboarding/{workspace_id}/complete`   — final submit, flips
///    `has_completed_onboarding` to `true`
///  * `POST /onboarding/{workspace_id}/invite`     — household invite link
///    for Step 3 ("Sync")
///  * `POST /dev/{workspace_id}/reset-state`       — dev-only, wipes the
///    workspace back to a fresh, un-onboarded state
class OnboardingRepository {
  const OnboardingRepository(this._client);

  final ApiClient _client;

  Future<OnboardingStatus> fetchStatus(String workspaceId) async {
    final json = await _client.getObject('/onboarding/$workspaceId');
    return OnboardingStatus.fromJson(json);
  }

  Future<OnboardingStatus> completeOnboarding(
    String workspaceId,
    OnboardingDraft draft,
  ) async {
    final json = await _client.postObject(
      '/onboarding/$workspaceId/complete',
      body: draft.toJson(),
    );
    // The endpoint echoes the new status; fall back to `true` if a future
    // revision only returns the persisted household payload.
    if (json.containsKey('has_completed_onboarding')) {
      return OnboardingStatus.fromJson(json);
    }
    return const OnboardingStatus(hasCompletedOnboarding: true);
  }

  Future<String> generateInviteLink(String workspaceId) async {
    final json = await _client.postObject('/onboarding/$workspaceId/invite');
    return json['invite_url'] as String? ?? '';
  }

  /// Development-only: resets backend state and un-flips onboarding so QA
  /// can re-run the funnel from scratch.
  Future<void> resetDevState(String workspaceId) async {
    await _client.postObject('/dev/$workspaceId/reset-state');
  }
}

final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => OnboardingRepository(ref.watch(apiClientProvider)),
);

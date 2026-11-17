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
/// the canonical records already exist, each persisted by its own
/// dedicated endpoint before this is ever called (see
/// `OnboardingPrerequisitesRepository`, `ProfileRepository`, and
/// `FinanceRepository.updateBudget`). This call is now a plain, bodyless
/// POST — sending a body it silently discards would only invite the next
/// engineer to assume it does something it never did.
///
/// POL-57 completion contract (current, canonical — supersedes SPEC-011C's
/// original prerequisite list above): ALWAYS required — a dietary profile,
/// and a fully-answered experience profile (`character_variant`,
/// `primary_goal`, `nutrition_personalization_enabled` all non-null).
/// CONDITIONAL — a body profile and a confirmed nutrition baseline are
/// required ONLY when `nutrition_personalization_enabled == true`; when it
/// is `false` (or still unanswered — which itself already blocks
/// completion via the experience-profile check), neither is required.
/// `Workspace.monthly_budget > 0` is NO LONGER a completion requirement at
/// all — `0` legitimately means "not configured yet".
///
/// SPEC-011F: there is no `POST /onboarding/{workspace_id}/invite` route,
/// and no invite/redemption domain exists anywhere in the current backend
/// or Flutter app at all — no persisted invite token, and (checked
/// exhaustively across `lib/`) no screen or deep link that could ever
/// *redeem* a link even if one were generated. That is not a partially-
/// wired feature; it is a UI stub for a feature that does not exist end to
/// end. Per the SPEC-011F correction, this repository no longer exposes a
/// method for it at all. The honest "not yet available" UI that replaced it
/// (the former V1 `SyncStep`, since removed) issued no network request.
class OnboardingRepository {
  const OnboardingRepository(this._client);

  final ApiClient _client;

  Future<OnboardingStatus> fetchStatus(String workspaceId) async {
    final json = await _client.getObject('/onboarding/$workspaceId');
    return OnboardingStatus.fromJson(json);
  }

  /// `PATCH /onboarding/{workspace_id}/active-workspace` (POL-57). Records
  /// WHICH of the authenticated user's workspaces is authoritative for
  /// their onboarding — the backend independently verifies real membership
  /// via `require_workspace_member` before accepting this, so a client
  /// cannot grant itself an active workspace it doesn't actually belong to.
  /// Called right after a successful invitation acceptance (see
  /// `OnboardingFlowController.acceptPreviewedInvitation`), once
  /// [workspaceId] is already known-real from
  /// `SessionController.refreshWorkspacesAndSelect`'s own result — never
  /// with a client-invented id.
  Future<OnboardingStatus> setActiveWorkspace(String workspaceId) async {
    final json = await _client.patchObject(
      '/onboarding/$workspaceId/active-workspace',
    );
    return OnboardingStatus.fromJson(json);
  }

  /// Marks onboarding complete. Callers must ensure every canonical
  /// prerequisite has already been persisted via its own endpoint —
  /// ALWAYS: dietary profile + a fully-answered experience profile;
  /// CONDITIONALLY (only when `nutrition_personalization_enabled ==
  /// true`): body profile + confirmed nutrition baseline. Budget is not a
  /// prerequisite (see class doc comment for the full POL-57 contract).
  /// This call only verifies those server-side and 422s with a precise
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
}

final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => OnboardingRepository(ref.watch(apiClientProvider)),
);

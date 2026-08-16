import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/local_storage.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';

/// SPEC-011B Phase 2 — local UX resume cache for the onboarding funnel.
///
/// HARD RULES this class exists to honour:
///  * this is **not** authoritative persistence — the backend's
///    `users.has_completed_onboarding` flag remains the only source of
///    truth for *whether* onboarding is done. This cache is never consulted
///    for that question — `AppGate` already decided this screen should be
///    showing, purely from the backend flag, before this cache is ever read,
///  * it only ever answers "which step was the person on", purely so a
///    relaunch mid-funnel doesn't dump them back at Step 1 — it never
///    invents or overrides backend state,
///  * nothing sensitive is stored: a household name, a budget number and
///    the in-progress body-profile/dietary/goal answers, all of which the
///    person is about to send to the backend anyway via their own
///    dedicated endpoint (see `OnboardingFlowController`). The nutrition
///    baseline preview/confirmation are deliberately NOT cached here — see
///    `OnboardingDraft.toJson`'s doc comment.
///
/// Storage is synchronous (`SharedPreferences`, pre-warmed in `main()` via
/// [sharedPreferencesProvider]) so [OnboardingFlowController.build] can stay
/// a plain, synchronous `Notifier` — no new async state machine.
class OnboardingLocalCache {
  const OnboardingLocalCache(this._prefs);

  final SharedPreferences _prefs;

  static const _stepKey = 'onboarding_resume_step_v1';
  static const _draftKey = 'onboarding_resume_draft_v1';

  ({OnboardingStep step, OnboardingDraft draft})? load() {
    final stepName = _prefs.getString(_stepKey);
    final draftJson = _prefs.getString(_draftKey);
    if (stepName == null || draftJson == null) return null;

    final step = OnboardingStep.values
        .where((s) => s.name == stepName)
        .cast<OnboardingStep?>()
        .firstWhere((s) => s != null, orElse: () => null);
    if (step == null) return null;

    try {
      final decoded = jsonDecode(draftJson) as Map<String, dynamic>;
      return (step: step, draft: OnboardingDraft.fromJson(decoded));
    } catch (_) {
      // A malformed local cache entry is a UX cache miss, not a crash.
      return null;
    }
  }

  Future<void> save(OnboardingStep step, OnboardingDraft draft) async {
    await _prefs.setString(_stepKey, step.name);
    await _prefs.setString(
      _draftKey,
      jsonEncode({...draft.toJson(), 'invite_url': draft.inviteUrl}),
    );
  }

  Future<void> clear() async {
    await _prefs.remove(_stepKey);
    await _prefs.remove(_draftKey);
  }
}

final onboardingLocalCacheProvider = Provider<OnboardingLocalCache>(
  (ref) => OnboardingLocalCache(ref.watch(sharedPreferencesProvider)),
);

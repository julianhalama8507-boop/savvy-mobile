import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../models/today_models.dart';

/// Repository for the Today (North Star) domain.
///
/// Endpoints (verified against the FastAPI routers):
///  * `GET  /today/{workspace_id}`
///  * `POST /meals/{workspace_id}/{plan_id}/done`  (the Magic Tap)
///
/// SPEC-016A: `skipMeal`/`rerollMeal` were removed — they called
/// `POST /meals/{workspace_id}/{plan_id}/skip` and `.../reroll`, which the
/// active `savvy/domain/meals/router.py` has never actually exposed (its
/// own docstring: "no recipe engine, no recommendation logic, no
/// skip/reroll endpoints"). Those calls would 404 in production; nothing
/// added a backend endpoint to match them, per the approved SPEC-016 plan
/// — the new deterministic Next Best Action has no "pool" to reroll from,
/// so a reroll affordance does not belong on it either.
class TodayRepository {
  const TodayRepository(this._client);

  final ApiClient _client;

  /// SPEC-025B: [context] is explicit, request-scoped only — sent as
  /// repeated `context=` query parameters, never persisted anywhere on
  /// this client (see `TodayController`'s in-memory-only context state).
  /// Omitting it (the default) behaves exactly as before.
  ///
  /// SPEC-029A: [busy] is a SEPARATE, CONFIDENT-only, on-device-derived
  /// fact — never a manual toggle, and deliberately NOT a member of
  /// [TodayContext] (see that enum's doc comment: it must never become a
  /// user-selectable chip). Sent as one more `context=busy` value
  /// alongside whatever [context] already carries, only when `true` — see
  /// `AvailabilityController.computeAvailabilityForToday` for the ONLY
  /// caller that ever passes `true` here, and only for a CONFIDENT busy
  /// read (never for `free`/`unknown`).
  Future<TodayResponse> fetchToday(
    String workspaceId, {
    Set<TodayContext> context = const {},
    bool busy = false,
  }) async {
    final contextValues = [
      ...context.map((c) => c.wireValue),
      if (busy) 'busy',
    ];
    final json = await _client.getObject(
      '/today/$workspaceId',
      query: {
        if (contextValues.isNotEmpty) 'context': contextValues,
        // Lets the backend pick the meal slot that is still ahead of the
        // user's own clock (the server runs in UTC).
        'local_hour': DateTime.now().hour,
      },
    );
    return TodayResponse.fromJson(json);
  }

  /// The Magic Tap: one tap updates calories, inventory (SPEC-016B: a
  /// linked recipe now really deducts, servings-scaled, FEFO, unit-safe)
  /// and the plan atomically on the backend (Principle 3). `planId` is a
  /// `MealPlanItem.id` UUID string, matching every other id in this file.
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) async {
    final json = await _client.postObject('/meals/$workspaceId/$planId/done');
    return MagicTapResult.fromJson(json);
  }

  // --- SPEC-025A: Today Action Lifecycle (corrected exposure model) -----
  //
  // `POST /today/{workspace_id}/next-best-action/...`. `recordShown` is the
  // ONLY call that carries `action_type`/`recommendation_fingerprint` — it
  // mints (or idempotently replays, via [idempotencyKey]) a server-issued
  // `exposure_id`. Every OTHER lifecycle call (dismiss/snooze/feedback/
  // accept) carries ONLY that `exposure_id` — the backend looks up its
  // `action_type`/`recommendation_fingerprint` from the exposure's own
  // `shown` row (see `today/actions_service.py::_load_exposure`), never
  // trusting a client-resent value. Never called from a background
  // fetch/prefetch/retry-of-GET — see `TodayController` for the exposure
  // cache that decides WHEN `shown` is actually sent and which
  // `idempotencyKey` a given attempt reuses vs. regenerates.

  /// Records that [action] was actually presented to the user.
  /// [idempotencyKey] identifies ONE logical shown submission — retrying
  /// this call with the SAME key always replays the SAME exposure; a
  /// genuinely new exposure of this recommendation (e.g. after an earlier
  /// snooze expires) must use a NEW key (see `TodayController`).
  Future<TodayActionEventResult> recordShown(
    String workspaceId,
    NextBestAction action, {
    required String idempotencyKey,
  }) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/shown',
      body: {
        'action_type': action.type.wireValue,
        'recommendation_fingerprint': action.recommendationFingerprint,
        'idempotency_key': idempotencyKey,
        'reason_facts': action.reasonFacts.toJson(),
      },
    );
    return TodayActionEventResult.fromJson(json);
  }

  Future<TodayActionEventResult> dismiss(
    String workspaceId,
    String exposureId,
    DismissReason reason,
  ) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/dismiss',
      body: {'exposure_id': exposureId, 'dismiss_reason': reason.wireValue},
    );
    return TodayActionEventResult.fromJson(json);
  }

  Future<TodayActionEventResult> snooze(
    String workspaceId,
    String exposureId,
    SnoozeWindow window,
  ) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/snooze',
      body: {'exposure_id': exposureId, 'snooze_window': window.wireValue},
    );
    return TodayActionEventResult.fromJson(json);
  }

  /// SPEC-025B: records that the currently shown [exposureId] was replaced
  /// by "Andere Idee". Weaker than dismiss/snooze — never enters
  /// persistent suppression or SPEC-025C's personal-fit learning (see
  /// `actions_service.py::record_replaced`). The caller is responsible for
  /// then recording a NEW `shown` for whichever alternative becomes the
  /// new visible primary — this call never does that itself.
  Future<TodayActionEventResult> replaced(
    String workspaceId,
    String exposureId,
  ) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/replaced',
      body: {'exposure_id': exposureId},
    );
    return TodayActionEventResult.fromJson(json);
  }

  Future<TodayActionEventResult> sendFeedback(
    String workspaceId,
    String exposureId, {
    required bool positive,
  }) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/feedback',
      body: {'exposure_id': exposureId, 'positive': positive},
    );
    return TodayActionEventResult.fromJson(json);
  }

  /// Records the user's deliberate intent to follow [action] — and, ONLY
  /// for `plannedMeal`, atomically invokes the canonical Meal Completion
  /// command server-side and reports `completed: true` on real success.
  /// Every other type stays navigation-only (`completed` is always
  /// false) — see `TodayActionAcceptResult`'s docstring.
  Future<TodayActionAcceptResult> accept(
    String workspaceId,
    String exposureId,
    NextBestAction action,
  ) async {
    final json = await _client.postObject(
      '/today/$workspaceId/next-best-action/accept',
      body: {'exposure_id': exposureId, 'action': action.action.toJson()},
    );
    return TodayActionAcceptResult.fromJson(json);
  }
}

final todayRepositoryProvider = Provider<TodayRepository>(
  (ref) => TodayRepository(ref.watch(apiClientProvider)),
);

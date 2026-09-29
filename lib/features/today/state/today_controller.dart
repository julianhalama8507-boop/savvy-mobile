import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/domain_sync.dart';
import '../../../core/observability/analytics.dart';
import '../../../core/observability/analytics_events.dart';
import '../../../core/utils/idempotency_key.dart';
import '../../auth/state/session_controller.dart';
import '../../availability/models/availability_models.dart';
import '../../availability/state/availability_controller.dart';
import '../data/today_repository.dart';
import '../models/today_models.dart';

/// State controller for the Today (North Star) screen.
///
/// Owns the async lifecycle of the `TodayResponse` and the "Magic Tap":
/// after every mutation the whole payload is re-fetched so calories,
/// inventory tiles and budget stay synchronous with the backend
/// (Principle 3: every action updates the whole system).
///
/// SPEC-025A (corrected) also owns the Today Action Lifecycle write calls.
/// Two identities that were previously conflated are now kept strictly
/// separate (see `today/identity.py`'s module docstring on the backend
/// side for the full rationale):
///
///  * `NextBestAction.recommendationFingerprint` — WHAT is being
///    recommended. Comes straight from `GET /today`, stable across
///    rebuilds/retries for as long as the underlying facts don't change.
///  * `exposure_id` — ONE concrete presentation/exposure lifecycle.
///    Server-issued, minted only by `POST .../next-best-action/shown`.
///    This controller caches the (still in-flight or already resolved)
///    exposure per `recommendationFingerprint` in [_exposures], keyed by a
///    STABLE idempotency key it generates once per genuinely new exposure
///    attempt ([_idempotencyKeys]) — a widget rebuild reuses the cached
///    exposure without any network call; a retry after a transient
///    failure reuses the SAME idempotency key; and once an exposure
///    concludes (dismissed/snoozed/accepted), its cache entry is cleared
///    so a LATER, genuinely new presentation of the same recommendation
///    (e.g. after a snooze expires) mints a brand-new exposure with a
///    brand-new idempotency key — never the stale one.
class TodayController extends AutoDisposeAsyncNotifier<TodayResponse> {
  final Map<String, String> _idempotencyKeys = {};
  final Map<String, Future<String>> _exposures = {};

  /// SPEC-025B: explicit, viewer-set, EPHEMERAL context — a plain
  /// in-memory field, never written to `SharedPreferences` or any
  /// profile/preference storage. It naturally resets whenever this
  /// controller itself is recreated (this is an `AutoDispose` notifier —
  /// leaving the Today screen and coming back starts a fresh instance),
  /// which is exactly the "reset when Today is freshly opened" rule.
  Set<TodayContext> _activeContext = {};

  Set<TodayContext> get activeContext => Set.unmodifiable(_activeContext);

  @override
  Future<TodayResponse> build() async {
    try {
      // SPEC-029A: CHECK-ONLY — never shows an OS permission dialog (see
      // `AvailabilityController.computeAvailabilityForToday`'s own
      // doc comment). Resolves to `unknown` (-> no `busy` sent) for a
      // disabled feature, an ungranted permission, or any failure —
      // fail-open, so a calendar problem can never break Today itself.
      final availability = await ref
          .read(availabilityControllerProvider.notifier)
          .computeAvailabilityForToday();
      return await ref.watch(todayRepositoryProvider).fetchToday(
            ref.watch(activeWorkspaceIdProvider),
            context: _activeContext,
            busy: availability == AvailabilityState.busy,
          );
    } catch (error) {
      // SPEC-028: the initial Today load — a clean, user-initiated boundary
      // (opening the Today tab). Deliberately NOT mirrored in [refresh]
      // below: that method is also called by `syncAllDomains` after ANY
      // other domain's mutation (see `domain_sync.dart`), so it cannot
      // reliably distinguish a user's pull-to-refresh from a background,
      // cross-domain sync — and background/sync failures must never emit
      // this analytics signal.
      final event = RecoverableErrorEvent.forFlow(RecoverableErrorFlow.today, error);
      if (event != null) analytics.capture(event);
      rethrow;
    }
  }

  /// Re-fetches the Today payload (pull-to-refresh, retry, cross-domain sync).
  Future<void> refresh() async {
    state = const AsyncLoading<TodayResponse>().copyWithPrevious(state);
    state = await AsyncValue.guard(() async {
      // SPEC-029A: see [build]'s identical comment — CHECK-ONLY, fail-open.
      final availability = await ref
          .read(availabilityControllerProvider.notifier)
          .computeAvailabilityForToday();
      return ref.read(todayRepositoryProvider).fetchToday(
            ref.read(activeWorkspaceIdProvider),
            context: _activeContext,
            busy: availability == AvailabilityState.busy,
          );
    });
  }

  /// SPEC-025B: flips [ctx] on/off (both flags may coexist, no hidden
  /// precedence between them) and re-fetches with the new context — the
  /// backend remains the sole authority on the resulting candidate set;
  /// this method never filters/reranks anything itself.
  ///
  /// POL-57 P1B: returns `true` when, after the re-fetch, there IS a
  /// current recommendation and its `recommendationFingerprint` is
  /// UNCHANGED from before the toggle — the caller uses this to show an
  /// honest "Berücksichtigt für deine Empfehlung." confirmation, so a tap
  /// that genuinely had no effect on today's top recommendation never
  /// looks like it silently did nothing. A real fingerprint change is
  /// already visible on its own via `NextBestActionCard`'s existing
  /// `AnimatedSwitcher` (keyed by fingerprint) — no separate change signal
  /// is needed for that case. `false` when there is no current
  /// recommendation at all (nothing to truthfully claim was "considered").
  Future<bool> toggleContext(TodayContext ctx) async {
    final beforeFingerprint = state.valueOrNull?.nextBestAction?.recommendationFingerprint;
    final next = Set<TodayContext>.of(_activeContext);
    if (!next.remove(ctx)) next.add(ctx);
    _activeContext = next;
    await refresh();
    final afterFingerprint = state.valueOrNull?.nextBestAction?.recommendationFingerprint;
    return afterFingerprint != null && beforeFingerprint == afterFingerprint;
  }

  /// The Magic Tap: `POST /meals/{ws}/{plan_id}/done`, then a full
  /// cross-domain refresh — the tap consumes inventory and debits the
  /// budget, so Kitchen, Shopping and Finance must resync (Principle 3).
  ///
  /// Returns the backend result so the UI can celebrate with the logged kcal.
  /// Throws [ApiException] on failure — the caller shows the error snackbar.
  ///
  /// Unrelated to the SPEC-025A Next Best Action lifecycle below — this is
  /// the meal timeline's own, independent completion path (see
  /// `macro_donut_card.dart`); [accept] is the ONE path that also records
  /// lifecycle events for the Next Best Action hero card specifically.
  Future<MagicTapResult> markDone(String planId) async {
    final result = await ref
        .read(todayRepositoryProvider)
        .markMealDone(ref.read(activeWorkspaceIdProvider), planId);
    await syncAllDomains(ref);
    return result;
  }

  // --- SPEC-025A: Today Action Lifecycle (corrected exposure model) -----

  /// Returns the exposure id for [action]'s CURRENT presentation —
  /// creating one (via `POST .../shown`) the first time this fingerprint
  /// is seen, or replaying/awaiting the already-in-flight one on every
  /// later call for the SAME fingerprint. A genuinely new presentation
  /// (after [_concludeExposure] clears the cache — see dismiss/snooze/
  /// accept below) always gets a fresh idempotency key and therefore a
  /// fresh exposure, never the old one.
  Future<String> _exposureIdFor(NextBestAction action) {
    final fingerprint = action.recommendationFingerprint;
    return _exposures.putIfAbsent(fingerprint, () async {
      final idempotencyKey =
          _idempotencyKeys.putIfAbsent(fingerprint, generateIdempotencyKey);
      try {
        final result = await ref.read(todayRepositoryProvider).recordShown(
              ref.read(activeWorkspaceIdProvider), action,
              idempotencyKey: idempotencyKey,
            );
        // SPEC-028: fired only now — after the backend `shown` write above
        // has already succeeded — never speculatively on every rebuild.
        analytics.capture(RecommendationPresented(action.type));
        return result.exposureId;
      } catch (e) {
        // Allow a later retry to reuse the SAME idempotency key (a
        // transient network failure may or may not have actually reached
        // the server) — only the resolved exposure/in-flight-future cache
        // entry is cleared, never the key itself.
        _exposures.remove(fingerprint);
        rethrow;
      }
    });
  }

  /// An exposure that has reached a concluding lifecycle event (dismissed/
  /// snoozed/accepted) is done — its cache entry (AND its idempotency key)
  /// is cleared so a genuinely later presentation of the SAME
  /// recommendation (e.g. this exact fingerprint resurfacing after a
  /// snooze expires) mints a brand-new exposure rather than silently
  /// reusing the concluded one.
  void _concludeExposure(NextBestAction action) {
    final fingerprint = action.recommendationFingerprint;
    _exposures.remove(fingerprint);
    _idempotencyKeys.remove(fingerprint);
  }

  /// Ensures `shown` has been recorded for [action]'s current exposure —
  /// safe to call from a widget's `initState`/post-frame callback on every
  /// build; a repeat call for the SAME fingerprint is a cache hit here
  /// (never a network request once resolved).
  Future<void> recordShownOnce(NextBestAction action) async {
    try {
      await _exposureIdFor(action);
    } catch (_) {
      // Best-effort: a failed `shown` write must never block or error the
      // Today screen itself — the card is already visibly presented
      // regardless of whether the backend managed to log it.
    }
  }

  /// Dismisses [action] with a closed-vocabulary [reason], then refreshes
  /// so the (now-suppressed) recommendation is replaced by whatever the
  /// backend honestly ranks next — never removed optimistically client-side.
  Future<void> dismiss(NextBestAction action, DismissReason reason) async {
    final exposureId = await _exposureIdFor(action);
    await ref
        .read(todayRepositoryProvider)
        .dismiss(ref.read(activeWorkspaceIdProvider), exposureId, reason);
    analytics.capture(RecommendationDismissed(action.type, reason));
    _concludeExposure(action);
    await refresh();
  }

  /// Snoozes [action] for the semantic [window], then refreshes.
  Future<void> snooze(NextBestAction action, SnoozeWindow window) async {
    final exposureId = await _exposureIdFor(action);
    await ref
        .read(todayRepositoryProvider)
        .snooze(ref.read(activeWorkspaceIdProvider), exposureId, window);
    _concludeExposure(action);
    await refresh();
  }

  /// Data collection only in SPEC-025A — never influences ranking. Does
  /// NOT conclude the exposure (feedback follows accept, which already
  /// concludes it — see [accept]).
  Future<void> sendFeedback(NextBestAction action, {required bool positive}) async {
    final exposureId = await _exposureIdFor(action);
    await ref.read(todayRepositoryProvider).sendFeedback(
          ref.read(activeWorkspaceIdProvider), exposureId, positive: positive,
        );
    analytics.capture(RecommendationFeedback(action.type, positive: positive));
  }

  /// Records the user's deliberate acceptance of [action] and — ONLY for
  /// `plannedMeal` — the backend's real canonical completion alongside it.
  /// Always followed by a full cross-domain refresh (Principle 3): even a
  /// navigation-only accept's `accepted` event can change what Today itself
  /// next ranks (e.g. repeat-fatigue-style future suppression), and a real
  /// `plannedMeal` completion mutates Inventory/Nutrition exactly like
  /// [markDone] already does.
  ///
  /// Deliberately does NOT clear the exposure cache the way [dismiss]/
  /// [snooze] do: unlike those, "accepted" is not "stop showing me this" —
  /// if the identical recommendation is still Top-1 after the refresh
  /// above (nothing about accept resolves it, e.g. a navigation-only
  /// type), a second tap correctly REPLAYS the same `accepted` event
  /// (backend idempotency) rather than minting a confusing second
  /// exposure for what is still, truthfully, the same presentation. This
  /// also keeps [sendFeedback] attachable to the exact accepted exposure.
  Future<TodayActionAcceptResult> accept(NextBestAction action) async {
    final exposureId = await _exposureIdFor(action);
    final result = await ref
        .read(todayRepositoryProvider)
        .accept(ref.read(activeWorkspaceIdProvider), exposureId, action);
    analytics.capture(RecommendationAccepted(action.type));
    // Only ever true for `plannedMeal` today — see
    // `TodayRepository.accept`'s doc comment.
    if (result.completed) {
      analytics.capture(RecommendationCompleted(action.type));
    }
    await syncAllDomains(ref);
    return result;
  }

  // --- SPEC-025B: replacement ("Andere Idee") ----------------------------

  /// Replaces [current] (the presently-shown primary) with [alternative] —
  /// one of the SAME `TodayResponse.alternatives` the backend already
  /// returned alongside [current], never a client-computed reordering.
  ///
  /// Records `replaced` for [current]'s exposure (weaker than dismiss —
  /// see `actions_service.py::record_replaced`; it does NOT suppress
  /// [current] from resurfacing on a later, independent refresh), then
  /// swaps the visible primary LOCALLY and immediately — no network
  /// round-trip is needed to show the alternative, since the backend
  /// already sent it in this same payload. `NextBestActionCard`'s own
  /// `didUpdateWidget` reacts to the fingerprint change and records a NEW
  /// `shown` for [alternative] exactly as it would for any other new
  /// primary — no special-casing needed there.
  ///
  /// This never mutates any domain state (no inventory/meal/shopping
  /// change happens here), so unlike [accept]/[markDone] it deliberately
  /// does NOT call `syncAllDomains` — Principle 3 only applies to actions
  /// that actually change shared system state.
  Future<void> replacePrimaryWithAlternative(
    NextBestAction current,
    NextBestAction alternative,
  ) async {
    final exposureId = await _exposureIdFor(current);
    try {
      await ref
          .read(todayRepositoryProvider)
          .replaced(ref.read(activeWorkspaceIdProvider), exposureId);
      analytics.capture(RecommendationReplaced(current.type));
    } finally {
      // Concluded either way: even if the write failed in flight, this
      // exposure's presentation is over from the UI's point of view —
      // matches dismiss/snooze's same finally-less-but-equivalent
      // behavior (a failed write there still calls _concludeExposure
      // via the caller's own error handling at the widget layer).
      _concludeExposure(current);
    }

    final previous = state.value;
    if (previous == null) return; // stale/disposed — nothing to swap locally.
    final remainingAlternatives = previous.alternatives
        .where((a) => a.recommendationFingerprint != alternative.recommendationFingerprint)
        .toList(growable: false);
    state = AsyncData(
      TodayResponse(
        workspaceId: previous.workspaceId,
        date: previous.date,
        dayState: previous.dayState,
        recommendation: previous.recommendation,
        nextBestAction: alternative,
        alternatives: remainingAlternatives,
        tiles: previous.tiles,
        macros: previous.macros,
        plan: previous.plan,
      ),
    );
  }
}

final todayControllerProvider =
    AsyncNotifierProvider.autoDispose<TodayController, TodayResponse>(
        TodayController.new);

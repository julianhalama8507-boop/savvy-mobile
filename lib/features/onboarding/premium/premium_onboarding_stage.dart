import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/state/session_controller.dart';
import '../../kitchen/data/inventory_repository.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../state/onboarding_inventory_gate.dart';

/// POL-57 Phase 5 — the Premium Onboarding V2 screen sequence.
///
/// This is UI-navigation stage ONLY — no domain data lives here. Every
/// canonical fact this enum's derivation reads (character/goal/household/
/// budget/dietary/nutrition/inventory) is owned by
/// [OnboardingFlowController]'s [OnboardingDraft] (itself backed by the
/// existing local resume cache and, for the experience-profile fields, the
/// backend) — this coordinator never duplicates or shadows any of it, it
/// only decides which screen currently corresponds to "the earliest
/// genuinely incomplete step" of that already-existing state.
///
/// `bodyProfile`/`nutritionBaseline` are the conditional nutrition subflow
/// (only reachable when `nutritionPersonalizationEnabled == true`).
/// `firstProof`/`shoppingContinuation`/`calendarOptional`/`ready` are a
/// simple linear tail after every mandatory gate is answered — none of
/// them block completion, and none of them are re-derived on resume (see
/// [PremiumOnboardingStageController.build]'s doc comment): a relaunch
/// deep in this tail resumes at [firstProof], which is honest and costs
/// nothing since nothing in the tail collects data.
enum PremiumOnboardingStage {
  companion,
  primaryGoal,
  householdReality,
  budget,
  foodMode,
  safety,
  nutritionGate,
  bodyProfile,
  nutritionBaseline,
  inventoryGenesis,
  firstProof,
  shoppingContinuation,
  calendarOptional,
  ready,
}

/// Drives which [PremiumOnboardingStage] is currently shown.
///
/// Deliberately `AutoDisposeAsyncNotifier`, not a plain synchronous
/// notifier: [build] must derive the INITIAL resume stage only once the
/// experience profile's server truth is definitely current, and
/// [OnboardingFlowController.build] itself only schedules that resync as a
/// fire-and-forget `Future.microtask` (so its own synchronous `build()`
/// can return immediately — see that method's doc comment). Reading the
/// draft on this controller's own synchronous first tick would race that
/// microtask and could derive a stage from stale (pre-resync) data. This
/// controller closes that race by explicitly awaiting
/// [OnboardingFlowController.syncExperienceProfileFromServer] itself
/// before deriving anything — redundant with the automatic resync (which
/// still exists, unchanged, for the underlying draft's own consumers), but
/// idempotent (a plain GET-and-mirror) and therefore free of any race or
/// double-write risk.
class PremiumOnboardingStageController
    extends AutoDisposeAsyncNotifier<PremiumOnboardingStage> {
  final List<PremiumOnboardingStage> _history = [];

  @override
  Future<PremiumOnboardingStage> build() async {
    // Deliberately `ref.read`, NOT `ref.watch`: this notifier itself calls
    // `syncExperienceProfileFromServer` below, which mutates
    // `OnboardingFlowController`'s state — watching that same provider
    // would re-invoke this `build()` every time that mutation happens,
    // which would call `syncExperienceProfileFromServer` again, mutating
    // state again, forever. A one-time snapshot read is exactly what
    // deriving the initial resume stage needs; nothing here needs to
    // react to every later change to the flow controller's state (each
    // screen calls `goTo` explicitly once it has actually persisted its
    // own answer).
    //
    // Riverpod also forbids a provider from writing to another provider's
    // state while ANY provider is still inside its synchronous build
    // prologue — calling `syncExperienceProfileFromServer` (which itself
    // writes `OnboardingFlowController`'s state before its own first
    // `await`) directly here would trip that assertion, since this
    // `build()` is still synchronously "in flight" up to its first real
    // suspension point. Yielding once first — a genuine microtask, not a
    // delay — ends that prologue safely before this notifier touches any
    // other provider's state.
    //
    // `ref.listen` (not `ref.watch`) keeps `onboardingFlowProvider` alive
    // for the duration of this async resolve — its own `autoDispose`
    // could otherwise tear it down mid-flight during the real network
    // round-trip below, before any screen widget has mounted its own
    // `ref.watch` to keep it alive — without re-invoking this `build()` on
    // every state change the way `ref.watch` would (see above).
    ref.listen(onboardingFlowProvider, (_, _) {});
    await Future<void>.value();
    await ref
        .read(onboardingFlowProvider.notifier)
        .syncExperienceProfileFromServer();
    final draft = ref.read(onboardingFlowProvider).draft;
    final session = ref.read(sessionControllerProvider).valueOrNull;
    var stage = _deriveStage(draft, session);

    // Signed beta rule: a cached "genesis done/skipped" is NOT inventory. A
    // user resuming past the Inventory step with zero REAL (server-persisted)
    // items is sent back to it. An unreadable count (offline) never blocks the
    // resume here - the backend refuses a completion without inventory anyway.
    if (stage.index > PremiumOnboardingStage.inventoryGenesis.index &&
        session != null) {
      try {
        final items = await ref
            .read(inventoryRepositoryProvider)
            .fetchInventory(session.workspaceId);
        if (items.length < kMinimumOnboardingInventoryItems) {
          stage = PremiumOnboardingStage.inventoryGenesis;
        }
      } catch (_) {
        // keep the derived stage
      }
    }
    return stage;
  }

  /// "Do not ask twice": the earliest stage whose canonical answer is
  /// still genuinely missing, given the freshest known draft. Every branch
  /// here reads a field [OnboardingFlowController] already owns — nothing
  /// is invented or guessed.
  static PremiumOnboardingStage _deriveStage(
    OnboardingDraft draft,
    SessionData? session,
  ) {
    if (draft.characterVariant == null) return PremiumOnboardingStage.companion;
    if (draft.primaryGoal == null) return PremiumOnboardingStage.primaryGoal;

    var householdAnswered = draft.householdJoinChoice != null;
    if (draft.householdJoinChoice == HouseholdJoinChoice.joinExisting &&
        session != null) {
      // POL-57 resume rule: invitation state is deliberately never cached
      // (see HouseholdInvitationState's doc comment), so a cached
      // `joinExisting` alone does not prove a join actually completed — it
      // only does if this session's ACTIVE workspace is genuinely not the
      // user's own personal default one, which is only true once
      // `refreshWorkspacesAndSelect` (called from a real, completed
      // acceptance) has actually run.
      final personalWorkspaceId = 'user-${session.userId}-workspace';
      householdAnswered = session.workspaceId != personalWorkspaceId;
    }
    if (!householdAnswered) return PremiumOnboardingStage.householdReality;

    final joinedExisting =
        draft.householdJoinChoice == HouseholdJoinChoice.joinExisting;
    if (!joinedExisting && !draft.budgetStepAnswered) {
      return PremiumOnboardingStage.budget;
    }

    if (draft.dietaryPreference == null) return PremiumOnboardingStage.foodMode;
    if (!draft.dietaryProfileCommitted) return PremiumOnboardingStage.safety;

    if (draft.nutritionPersonalizationEnabled == null) {
      return PremiumOnboardingStage.nutritionGate;
    }
    if (draft.nutritionPersonalizationEnabled == true &&
        !draft.baselineIsConfirmed) {
      return draft.bodyProfileValid
          ? PremiumOnboardingStage.nutritionBaseline
          : PremiumOnboardingStage.bodyProfile;
    }

    if (draft.inventoryGenesisStatus == null) {
      return PremiumOnboardingStage.inventoryGenesis;
    }

    return PremiumOnboardingStage.firstProof;
  }

  /// Advances forward, remembering [PremiumOnboardingStage] so [goBack] can
  /// return to it. Never rolls back or clears any already-persisted
  /// canonical answer — this only changes which screen is on screen.
  void goTo(PremiumOnboardingStage stage) {
    final current = state.valueOrNull;
    if (current != null) _history.add(current);
    state = AsyncData(stage);
  }

  bool get canGoBack => _history.isNotEmpty;

  /// Revisits the immediately previous screen. Safe by construction: going
  /// back never clears the draft's already-set values (a screen simply
  /// re-shows the current selection, which the user may then explicitly
  /// change through its own canonical setter).
  void goBack() {
    if (_history.isEmpty) return;
    state = AsyncData(_history.removeLast());
  }
}

final premiumOnboardingStageProvider = AsyncNotifierProvider.autoDispose<
  PremiumOnboardingStageController,
  PremiumOnboardingStage
>(PremiumOnboardingStageController.new);

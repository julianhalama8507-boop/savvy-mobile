import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/auth/data/workspace_repository.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/onboarding/data/onboarding_prerequisites_repository.dart';
import 'package:savvy/features/onboarding/data/onboarding_repository.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';

import 'onboarding_resume_controller_test.dart' show FakeOnboardingRepository;
import 'support/fake_analytics.dart';
import 'support/fake_session_controller.dart';

/// POL-57 / Premium Onboarding V2 — Phase 2 data/state foundation.
///
/// Covers: conditional nutrition flow (declined vs enabled), the household
/// invitation-join sub-flow (preview-before-accept, authoritative workspace
/// selection, budget non-overwrite), personal-workspace budget
/// orchestration, inventory-genesis state, First Proof eligibility, and the
/// server-overrides-stale-local-cache resume rule for the experience
/// profile. Mirrors this codebase's established fake-repository (never
/// fake-HTTP) testing pattern throughout.

class FakeFinanceRepository implements FinanceRepository {
  int updateBudgetCallCount = 0;
  String? lastWorkspaceId;
  double? lastBudget;

  @override
  Future<void> updateBudget(String workspaceId, double monthlyBudget) async {
    updateBudgetCallCount++;
    lastWorkspaceId = workspaceId;
    lastBudget = monthlyBudget;
  }

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<Efficiency> fetchEfficiency(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<LedgerStatus> fetchLedger(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<LedgerStatus> settle(String workspaceId, LedgerEntry entry) =>
      throw UnimplementedError();

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<void> deleteExpense(String workspaceId, String expenseId) =>
      throw UnimplementedError();

  @override
  Future<Expense> createExpense(
    String workspaceId, {
    required double amount,
    required String description,
    String? category,
    DateTime? occurredAt,
    String? payerMemberId,
    ExpenseSplitInput? split,
    String? idempotencyKey,
  }) => throw UnimplementedError();
}

class FakeOnboardingHouseholdRepository implements HouseholdRepository {
  int previewCallCount = 0;
  int acceptCallCount = 0;
  String? lastPreviewToken;
  String? lastAcceptToken;
  Object? previewError;
  Object? acceptError;
  String joinedWorkspaceId = 'joined-ws';

  @override
  Future<InvitationPreview> previewInvitation(String token) async {
    previewCallCount++;
    lastPreviewToken = token;
    final err = previewError;
    if (err != null) throw err;
    return InvitationPreview(
      id: 'preview-id',
      workspaceName: 'WG Test',
      expiresAt: DateTime.now().add(const Duration(days: 7)),
      state: InvitationState.pending,
    );
  }

  @override
  Future<InvitationAcceptResult> acceptInvitation(String token) async {
    acceptCallCount++;
    lastAcceptToken = token;
    final err = acceptError;
    if (err != null) throw err;
    return InvitationAcceptResult(
      workspaceId: joinedWorkspaceId,
      workspaceName: 'WG Test',
      member: const HouseholdMember(
        id: 'member-1',
        userId: 1,
        name: 'Test User',
        isActive: true,
        balance: 0,
        isMe: true,
      ),
    );
  }

  @override
  Future<Household> fetchHousehold(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<Household> setMode(String workspaceId, HouseholdMode mode) =>
      throw UnimplementedError();

  @override
  Future<HouseholdMember> addMember(
    String workspaceId, {
    required String name,
  }) => throw UnimplementedError();

  @override
  Future<HouseholdMember> updateMember(
    String workspaceId,
    String memberId, {
    String? name,
    bool? isActive,
  }) => throw UnimplementedError();

  @override
  Future<InvitationCreateResult> createInvitation(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<List<Invitation>> listInvitations(String workspaceId) =>
      throw UnimplementedError();

  @override
  Future<void> revokeInvitation(String workspaceId, String invitationId) =>
      throw UnimplementedError();
}

class FakeWorkspaceRepository implements WorkspaceRepository {
  FakeWorkspaceRepository(this.memberships);
  List<WorkspaceSummary> memberships;

  @override
  Future<List<WorkspaceSummary>> listMine(String accessToken) async =>
      memberships;
}

class FakeOnboardingProfileRepository implements ProfileRepository {
  UserExperienceProfile? experienceProfile;
  int patchCallCount = 0;

  @override
  Future<UserExperienceProfile?> getExperienceProfile() async =>
      experienceProfile;

  @override
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) async {
    patchCallCount++;
    final current = experienceProfile;
    experienceProfile = UserExperienceProfile(
      characterVariant: characterVariant ?? current?.characterVariant,
      primaryGoal: primaryGoal ?? current?.primaryGoal,
      nutritionPersonalizationEnabled:
          nutritionPersonalizationEnabled ??
          current?.nutritionPersonalizationEnabled,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    return experienceProfile!;
  }

  @override
  Future<AuthUser> getCurrentUser() => throw UnimplementedError();

  @override
  Future<AuthUser> updateDisplayName(String displayName) =>
      throw UnimplementedError();

  @override
  Future<BodyProfile?> getBodyProfile() => throw UnimplementedError();

  @override
  Future<BodyProfile> putBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) => throw UnimplementedError();

  @override
  Future<DietaryProfile?> getDietaryProfile() => throw UnimplementedError();

  @override
  Future<DietaryProfile> putDietaryProfile({
    required DietaryPreference dietaryPreference,
    required List<String> restrictions,
  }) => throw UnimplementedError();

  @override
  Future<NutritionBaseline?> getNutritionBaseline() =>
      throw UnimplementedError();

  @override
  Future<NutritionBaselinePreview> calculateNutritionBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) => throw UnimplementedError();

  @override
  Future<NutritionBaseline> confirmNutritionBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) => throw UnimplementedError();
}

const _preview = NutritionBaselinePreview(
  dailyCalories: 2000,
  proteinG: 150,
  carbsG: 200,
  fatG: 67,
  bmr: 1500,
  tdee: 2300,
  clampedToMinimum: false,
  sexAssumptionNote: '',
  bodyProfileUpdatedAt: '2026-01-01T00:00:00+00:00',
);

class FakeOnboardingPrerequisitesRepository
    implements OnboardingPrerequisitesRepository {
  int saveBodyProfileCallCount = 0;
  int saveDietaryProfileCallCount = 0;
  int calculateCallCount = 0;
  int confirmCallCount = 0;

  @override
  Future<void> saveBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) async {
    saveBodyProfileCallCount++;
  }

  List<String>? lastRestrictions;

  @override
  Future<void> saveDietaryProfile(
    DietaryPreference preference, {
    List<String> restrictions = const <String>[],
  }) async {
    saveDietaryProfileCallCount++;
    lastRestrictions = restrictions;
  }

  @override
  Future<NutritionBaselinePreview> calculateBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) async {
    calculateCallCount++;
    return _preview;
  }

  @override
  Future<ConfirmedBaseline> confirmBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) async {
    confirmCallCount++;
    return ConfirmedBaseline.fromPreview(preview);
  }
}

/// Bypasses `build()`'s local-cache read so a test can start from a
/// precisely chosen state — same technique
/// `onboarding_flow_controller_test.dart`'s `_SeededFlowController` uses.
class _SeededController extends OnboardingFlowController {
  _SeededController(this._seed);
  final OnboardingFlowState _seed;

  @override
  OnboardingFlowState build() => _seed;
}

class _Repos {
  _Repos({
    FakeOnboardingRepository? onboarding,
    FakeFinanceRepository? finance,
    FakeOnboardingHouseholdRepository? household,
    FakeOnboardingProfileRepository? profile,
    FakeOnboardingPrerequisitesRepository? prerequisites,
    List<WorkspaceSummary>? workspaces,
  }) : onboarding = onboarding ?? FakeOnboardingRepository(),
       finance = finance ?? FakeFinanceRepository(),
       household = household ?? FakeOnboardingHouseholdRepository(),
       profile = profile ?? FakeOnboardingProfileRepository(),
       prerequisites = prerequisites ?? FakeOnboardingPrerequisitesRepository(),
       workspaces = FakeWorkspaceRepository(
         workspaces ??
             const [
               WorkspaceSummary(
                 id: 'test-workspace',
                 name: 'Test Workspace',
                 mode: 'single',
                 memberId: 'test-member',
                 isOwnerRole: true,
               ),
             ],
       );

  final FakeOnboardingRepository onboarding;
  final FakeFinanceRepository finance;
  final FakeOnboardingHouseholdRepository household;
  final FakeOnboardingProfileRepository profile;
  final FakeOnboardingPrerequisitesRepository prerequisites;
  final FakeWorkspaceRepository workspaces;
}

Future<ProviderContainer> _makeContainer(
  _Repos repos, {
  OnboardingFlowState Function()? seed,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final overrides = [
    sharedPreferencesProvider.overrideWithValue(prefs),
    onboardingRepositoryProvider.overrideWithValue(repos.onboarding),
    financeRepositoryProvider.overrideWithValue(repos.finance),
    householdRepositoryProvider.overrideWithValue(repos.household),
    profileRepositoryProvider.overrideWithValue(repos.profile),
    onboardingPrerequisitesRepositoryProvider.overrideWithValue(
      repos.prerequisites,
    ),
    workspaceRepositoryProvider.overrideWithValue(repos.workspaces),
    fakeSessionOverride,
    if (seed != null)
      onboardingFlowProvider.overrideWith(() => _SeededController(seed())),
  ];
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  final subscription = container.listen(onboardingFlowProvider, (_, _) {});
  addTearDown(subscription.close);
  return container;
}

void main() {
  group('POL-57 conditional nutrition flow — strict tri-state guard', () {
    test('A. nutritionPersonalizationEnabled == null (not answered yet): '
        'calculateBaseline performs ZERO backend calls', () async {
      final repos = _Repos();
      final container = await _makeContainer(repos);
      final controller = container.read(onboardingFlowProvider.notifier);

      // Deliberately never call setNutritionPersonalizationEnabled at
      // all — the field stays at its true initial state: null.
      expect(
        container
            .read(onboardingFlowProvider)
            .draft
            .nutritionPersonalizationEnabled,
        isNull,
      );
      controller.setGoalType(GoalType.health); // goalInputValid == true

      await controller.calculateBaseline();

      expect(
        repos.prerequisites.calculateCallCount,
        0,
        reason:
            'null must never be treated as implicit consent — only an '
            'explicit true may trigger a calculation',
      );
      expect(
        container.read(onboardingFlowProvider).draft.baselinePreview,
        isNull,
      );
      expect(controller.requiresNutritionBaseline, isFalse);
    });

    test('B. nutritionPersonalizationEnabled == null (not answered yet): '
        'confirmBaseline performs ZERO backend calls', () async {
      final repos = _Repos();
      // Seed a baselinePreview directly (bypassing calculateBaseline) so
      // this test isolates confirmBaseline's OWN guard — proving it
      // independently refuses to run on null, not merely inheriting
      // calculateBaseline's refusal to ever populate a preview.
      final container = await _makeContainer(
        repos,
        seed:
            () => const OnboardingFlowState(
              step: OnboardingStep.nutritionBaseline,
              draft: OnboardingDraft(
                goalType: GoalType.health,
                baselinePreview: _preview,
                // nutritionPersonalizationEnabled left at its null default.
              ),
            ),
      );
      final controller = container.read(onboardingFlowProvider.notifier);
      expect(
        container
            .read(onboardingFlowProvider)
            .draft
            .nutritionPersonalizationEnabled,
        isNull,
      );

      await controller.confirmBaseline();

      expect(
        repos.prerequisites.confirmCallCount,
        0,
        reason:
            'null must never be treated as implicit consent — only an '
            'explicit true may trigger a confirmation',
      );
      expect(
        container.read(onboardingFlowProvider).draft.confirmedBaseline,
        isNull,
      );
    });

    test(
      'C. nutrition explicitly declined (false): '
      'calculateBaseline/confirmBaseline still perform ZERO backend calls',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.setNutritionPersonalizationEnabled(false);
        controller.setGoalType(GoalType.health); // goalInputValid == true

        await controller.calculateBaseline();
        await controller.confirmBaseline();

        expect(repos.prerequisites.calculateCallCount, 0);
        expect(repos.prerequisites.confirmCallCount, 0);
        expect(
          container.read(onboardingFlowProvider).draft.baselinePreview,
          isNull,
        );
        expect(
          container.read(onboardingFlowProvider).draft.confirmedBaseline,
          isNull,
        );
        expect(controller.requiresNutritionBaseline, isFalse);
      },
    );

    test(
      'D. nutrition explicitly enabled (true): '
      'calculateBaseline then confirmBaseline both follow the normal flow',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.setNutritionPersonalizationEnabled(true);
        controller.setGoalType(GoalType.health);
        expect(controller.requiresNutritionBaseline, isTrue);

        await controller.calculateBaseline();
        expect(repos.prerequisites.calculateCallCount, 1);
        expect(
          container.read(onboardingFlowProvider).draft.baselinePreview,
          isNotNull,
        );

        await controller.confirmBaseline();
        expect(repos.prerequisites.confirmCallCount, 1);
        expect(
          container.read(onboardingFlowProvider).draft.confirmedBaseline,
          isNotNull,
        );
      },
    );

    test(
      'switching from enabled to declined clears any existing preview/confirmation',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.setNutritionPersonalizationEnabled(true);
        controller.setGoalType(GoalType.health);
        await controller.calculateBaseline();
        await controller.confirmBaseline();
        expect(
          container.read(onboardingFlowProvider).draft.confirmedBaseline,
          isNotNull,
        );

        await controller.setNutritionPersonalizationEnabled(false);

        expect(
          container.read(onboardingFlowProvider).draft.baselinePreview,
          isNull,
        );
        expect(
          container.read(onboardingFlowProvider).draft.confirmedBaseline,
          isNull,
        );
      },
    );
  });

  group('POL-57 experience-profile server-wins resume rule', () {
    test(
      'syncExperienceProfileFromServer overwrites a stale local draft value',
      () async {
        final repos = _Repos();
        repos.profile.experienceProfile = const UserExperienceProfile(
          characterVariant: CharacterVariant.diverse,
          updatedAt: '2026-09-27T00:00:00+00:00',
        );
        final container = await _makeContainer(
          repos,
          seed:
              () => const OnboardingFlowState(
                step: OnboardingStep.welcome,
                // A locally-seeded value standing in for a stale/pre-existing
                // draft — the real app never persists this to cache (see
                // OnboardingDraft.toJson), but this proves the sync method itself
                // enforces server-wins regardless of how a stale value got there.
                draft: OnboardingDraft(
                  characterVariant: CharacterVariant.poldi,
                ),
              ),
        );
        final controller = container.read(onboardingFlowProvider.notifier);
        expect(
          container.read(onboardingFlowProvider).draft.characterVariant,
          CharacterVariant.poldi,
        );

        await controller.syncExperienceProfileFromServer();

        expect(
          container.read(onboardingFlowProvider).draft.characterVariant,
          CharacterVariant.diverse,
          reason: 'server truth must override the stale local value',
        );
      },
    );

    test(
      'a 404 (nothing chosen anywhere yet) leaves the draft truthfully null',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.syncExperienceProfileFromServer();

        final draft = container.read(onboardingFlowProvider).draft;
        expect(draft.characterVariant, isNull);
        expect(draft.primaryGoal, isNull);
        expect(draft.nutritionPersonalizationEnabled, isNull);
      },
    );
  });

  group('POL-57 automatic resume lifecycle — build() wires the sync in, '
      'no manual call required', () {
    test(
      'server values appear automatically right after controller creation, '
      'with NO call to syncExperienceProfileFromServer anywhere in the test',
      () async {
        final repos = _Repos();
        // Represents what a PRIOR app session already PATCHed to the
        // backend — the fake repository instance stands in for durable
        // server state across the "relaunch" this group simulates.
        repos.profile.experienceProfile = const UserExperienceProfile(
          characterVariant: CharacterVariant.polina,
          primaryGoal: PrimaryGoal.reduceWaste,
          nutritionPersonalizationEnabled: true,
          updatedAt: '2026-09-27T00:00:00+00:00',
        );

        // A plain (non-seeded) container — this goes through the REAL
        // `build()`, which is exactly the lifecycle path under test.
        final container = await _makeContainer(repos);

        // Let the microtask `build()` scheduled flush before asserting.
        await Future<void>.delayed(Duration.zero);

        final draft = container.read(onboardingFlowProvider).draft;
        expect(
          draft.characterVariant,
          CharacterVariant.polina,
          reason:
              'must be restored automatically — no manual sync call was made',
        );
        expect(draft.primaryGoal, PrimaryGoal.reduceWaste);
        expect(draft.nutritionPersonalizationEnabled, isTrue);
      },
    );

    test('a 404 via the real lifecycle path leaves the draft truthfully null, '
        'automatically, with no manual call', () async {
      final repos = _Repos(); // no experienceProfile set -> 404
      final container = await _makeContainer(repos);

      await Future<void>.delayed(Duration.zero);

      final draft = container.read(onboardingFlowProvider).draft;
      expect(draft.characterVariant, isNull);
      expect(draft.primaryGoal, isNull);
      expect(draft.nutritionPersonalizationEnabled, isNull);
    });

    test('full select -> close -> relaunch simulation: values PATCHed in one '
        'controller/container instance are automatically restored in a '
        'brand-new instance, without any manual UI action', () async {
      final repos = _Repos();

      // Session 1: the user actually selects values; each setter PATCHes
      // through the real repository call path.
      final firstContainer = await _makeContainer(repos);
      final firstController = firstContainer.read(
        onboardingFlowProvider.notifier,
      );
      await firstController.setCharacterVariant(CharacterVariant.neutral);
      await firstController.setPrimaryGoal(PrimaryGoal.eatBetter);
      await firstController.setNutritionPersonalizationEnabled(false);
      expect(repos.profile.patchCallCount, 3);

      // "App is closed, then relaunched": a brand-new, entirely
      // independent container/controller — sharing no in-memory state
      // with `firstContainer` (each `ProviderContainer` is its own
      // isolated provider graph, exactly like a fresh app process) —
      // except the same backing fake repository standing in for the
      // real backend, which does not forget anything just because the
      // app closed. (`firstContainer` is left alive and cleaned up by
      // its own registered teardown; disposing it here isn't needed to
      // prove the point and would double up with that teardown.)
      final secondContainer = await _makeContainer(repos);
      await Future<void>.delayed(Duration.zero);

      final resumedDraft = secondContainer.read(onboardingFlowProvider).draft;
      expect(
        resumedDraft.characterVariant,
        CharacterVariant.neutral,
        reason:
            'onboarding state must reflect server values after relaunch, '
            'without requiring any manual UI action',
      );
      expect(resumedDraft.primaryGoal, PrimaryGoal.eatBetter);
      expect(resumedDraft.nutritionPersonalizationEnabled, isFalse);
    });
  });

  group('POL-57 household invitation join sub-flow', () {
    test('preview must happen before acceptance is even possible', () async {
      final repos = _Repos();
      final container = await _makeContainer(repos);
      final controller = container.read(onboardingFlowProvider.notifier);

      final acceptedWithoutPreview =
          await controller.acceptPreviewedInvitation();

      expect(acceptedWithoutPreview, isFalse);
      expect(repos.household.acceptCallCount, 0);

      await controller.previewInvitation('some-token');
      expect(repos.household.previewCallCount, 1);
      expect(
        repos.household.acceptCallCount,
        0,
        reason: 'preview alone must never join anything',
      );
      expect(
        container.read(onboardingFlowProvider).invitation.isPreviewed,
        isTrue,
      );
    });

    test(
      'accepting a previewed invitation refreshes and selects the authoritative joined workspace',
      () async {
        final repos = _Repos(
          workspaces: const [
            WorkspaceSummary(
              id: 'test-workspace',
              name: 'Test Workspace',
              mode: 'single',
              memberId: 'test-member',
              isOwnerRole: true,
            ),
            WorkspaceSummary(
              id: 'joined-ws',
              name: 'WG Test',
              mode: 'shared',
              memberId: 'member-1',
              isOwnerRole: false,
            ),
          ],
        );
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.previewInvitation('real-token');
        final accepted = await controller.acceptPreviewedInvitation();

        expect(accepted, isTrue);
        expect(repos.household.acceptCallCount, 1);
        expect(repos.household.lastAcceptToken, 'real-token');

        final session = container.read(sessionControllerProvider).value!;
        expect(
          session.workspaceId,
          'joined-ws',
          reason:
              'the newly joined workspace id comes from the backend accept '
              'response, verified again via /workspaces/mine — never a '
              'client-invented id',
        );

        expect(
          repos.onboarding.setActiveWorkspaceCallCount,
          1,
          reason:
              'must set onboarding active workspace through the existing canonical path',
        );
        expect(
          container.read(onboardingFlowProvider).draft.householdJoinChoice,
          HouseholdJoinChoice.joinExisting,
        );
        expect(
          container.read(onboardingFlowProvider).invitation.isAccepted,
          isTrue,
        );
      },
    );

    test(
      'a joined workspace’s existing budget is never overwritten by onboarding',
      () async {
        final repos = _Repos(
          workspaces: const [
            WorkspaceSummary(
              id: 'test-workspace',
              name: 'Test Workspace',
              mode: 'single',
              memberId: 'test-member',
              isOwnerRole: true,
            ),
            WorkspaceSummary(
              id: 'joined-ws',
              name: 'WG Test',
              mode: 'shared',
              memberId: 'member-1',
              isOwnerRole: false,
            ),
          ],
        );
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);
        await controller.previewInvitation('real-token');
        await controller.acceptPreviewedInvitation();

        // Even if the user still drags the (later-phase) budget UI to a
        // value, the joined-workspace guard must refuse to write it.
        controller.setMonthlyBudget(999);
        final committed = await controller.commitBudgetIfNeeded();

        expect(committed, isTrue, reason: 'refusing to write is not a failure');
        expect(
          repos.finance.updateBudgetCallCount,
          0,
          reason: "the joined household's existing budget is authoritative",
        );
      },
    );

    test(
      'a failed workspace refresh after a successful accept is a recoverable error, not silent',
      () async {
        final repos =
            _Repos(); // 'joined-ws' deliberately NOT in the workspace list
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);
        await controller.previewInvitation('real-token');

        final accepted = await controller.acceptPreviewedInvitation();

        expect(accepted, isFalse);
        expect(
          repos.household.acceptCallCount,
          1,
          reason: 'accept itself did succeed',
        );
        expect(
          container.read(onboardingFlowProvider).invitation.status,
          HouseholdInvitationStatus.error,
        );
        expect(
          container.read(onboardingFlowProvider).invitation.error,
          isNotNull,
        );
      },
    );
  });

  group('POL-57 personal/new-workspace budget orchestration', () {
    test(
      'a real budget on a non-joined workspace uses FinanceRepository.updateBudget',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.setMonthlyBudget(300);
        final committed = await controller.commitBudgetIfNeeded();

        expect(committed, isTrue);
        expect(repos.finance.updateBudgetCallCount, 1);
        expect(repos.finance.lastWorkspaceId, 'test-workspace');
        expect(repos.finance.lastBudget, 300);
      },
    );

    test(
      'a skipped (null) budget writes nothing at all — not even a 0',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.setMonthlyBudget(null);
        final committed = await controller.commitBudgetIfNeeded();

        expect(committed, isTrue);
        expect(repos.finance.updateBudgetCallCount, 0);
      },
    );
  });

  group('POL-57 inventory genesis state', () {
    test(
      'completed and skipped are distinct, independently observable states',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.setInventoryGenesisStatus(InventoryGenesisStatus.skipped);
        expect(
          container.read(onboardingFlowProvider).draft.inventoryGenesisStatus,
          InventoryGenesisStatus.skipped,
        );

        controller.setInventoryGenesisStatus(InventoryGenesisStatus.completed);
        expect(
          container.read(onboardingFlowProvider).draft.inventoryGenesisStatus,
          InventoryGenesisStatus.completed,
        );
      },
    );
  });

  group('POL-57 First Proof eligibility', () {
    test(
      'a skipped inventory genesis never reads as inventory knowledge',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.setInventoryGenesisStatus(InventoryGenesisStatus.skipped);

        expect(controller.firstProofEligibility.hasInventoryKnowledge, isFalse);
      },
    );

    test(
      'a completed inventory genesis does read as inventory knowledge',
      () async {
        final repos = _Repos();
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.setInventoryGenesisStatus(InventoryGenesisStatus.completed);

        expect(controller.firstProofEligibility.hasInventoryKnowledge, isTrue);
      },
    );

    test('canRequestProof is false until a primary goal is known', () async {
      final repos = _Repos();
      final container = await _makeContainer(repos);
      final controller = container.read(onboardingFlowProvider.notifier);

      expect(controller.firstProofEligibility.canRequestProof, isFalse);

      await controller.setPrimaryGoal(PrimaryGoal.eatBetter);

      expect(controller.firstProofEligibility.canRequestProof, isTrue);
      expect(
        controller.firstProofEligibility.primaryGoal,
        PrimaryGoal.eatBetter,
      );
    });
  });

  group('POL-57 analytics — no PII/private data regression', () {
    late FakeAnalytics fake;
    setUp(() => analytics = fake = FakeAnalytics());
    tearDown(() => analytics = const NoOpAnalytics());

    test(
      'workspace_joined fires on successful acceptance and carries no token/id/name',
      () async {
        final repos = _Repos(
          workspaces: const [
            WorkspaceSummary(
              id: 'test-workspace',
              name: 'Test Workspace',
              mode: 'single',
              memberId: 'test-member',
              isOwnerRole: true,
            ),
            WorkspaceSummary(
              id: 'joined-ws',
              name: 'WG Test',
              mode: 'shared',
              memberId: 'member-1',
              isOwnerRole: false,
            ),
          ],
        );
        final container = await _makeContainer(repos);
        final controller = container.read(onboardingFlowProvider.notifier);

        await controller.previewInvitation('super-secret-token');
        await controller.acceptPreviewedInvitation();

        final events = fake.captured.whereType<WorkspaceJoined>();
        expect(events, hasLength(1));
        expect(
          events.single.properties,
          isEmpty,
          reason:
              'workspace_joined must never carry the token, workspace id, or any name',
        );
      },
    );
  });
}

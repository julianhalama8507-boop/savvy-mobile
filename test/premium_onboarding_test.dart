import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/onboarding/data/onboarding_prerequisites_repository.dart';
import 'package:savvy/features/onboarding/data/onboarding_repository.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/premium/premium_onboarding_screen.dart';
import 'package:savvy/features/onboarding/premium/premium_onboarding_stage.dart';
import 'package:savvy/features/onboarding/premium/screens/companion_and_goal_screens.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';

import 'onboarding_resume_controller_test.dart' show FakeOnboardingRepository;
import 'support/fake_session_controller.dart';

/// POL-57 Phase 5 — Premium Onboarding V2 coverage: the stage-derivation
/// "do not ask twice" resume rule, and the new
/// [OnboardingFlowController] methods this phase adds
/// ([OnboardingFlowController.confirmHouseholdReality],
/// [OnboardingFlowController.commitDietaryProfileIfNeeded],
/// [OnboardingFlowController.commitBodyProfileIfNeeded],
/// [OnboardingFlowController.markBudgetStepAnswered]). Reuses this
/// codebase's established fake-repository (never fake-HTTP) pattern.

class _FakeHouseholdRepository implements HouseholdRepository {
  int setModeCallCount = 0;
  String? lastWorkspaceId;
  HouseholdMode? lastMode;
  Object? setModeError;

  @override
  Future<Household> setMode(String workspaceId, HouseholdMode mode) async {
    setModeCallCount++;
    lastWorkspaceId = workspaceId;
    lastMode = mode;
    final err = setModeError;
    if (err != null) throw err;
    return Household(
      workspaceId: workspaceId,
      mode: mode,
      currentUserId: 1,
      currentMemberId: 'member-1',
      members: const [],
    );
  }

  @override
  Future<Household> fetchHousehold(String workspaceId) =>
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
  @override
  Future<InvitationPreview> previewInvitation(String token) =>
      throw UnimplementedError();
  @override
  Future<InvitationAcceptResult> acceptInvitation(String token) =>
      throw UnimplementedError();
}

class _FakePrerequisitesRepository
    implements OnboardingPrerequisitesRepository {
  int saveDietaryProfileCallCount = 0;
  int saveBodyProfileCallCount = 0;
  DietaryPreference? lastPreference;
  List<String>? lastRestrictions;

  @override
  Future<void> saveDietaryProfile(
    DietaryPreference preference, {
    List<String> restrictions = const <String>[],
  }) async {
    saveDietaryProfileCallCount++;
    lastPreference = preference;
    lastRestrictions = restrictions;
  }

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

  @override
  Future<NutritionBaselinePreview> calculateBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) => throw UnimplementedError();

  @override
  Future<ConfirmedBaseline> confirmBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) => throw UnimplementedError();
}

class _FakeFinanceRepository implements FinanceRepository {
  @override
  Future<void> updateBudget(String workspaceId, double monthlyBudget) async {}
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

/// Bypasses `build()`'s local-cache read so a test can start from a
/// precisely chosen seed — same technique already established by
/// `onboarding_flow_controller_pol57_test.dart`'s `_SeededController`.
class _SeededController extends OnboardingFlowController {
  _SeededController(this._seed);
  final OnboardingFlowState _seed;

  @override
  OnboardingFlowState build() => _seed;
}

/// `PremiumOnboardingStageController.build` always re-syncs the experience
/// profile from the server before deriving a stage (see that class's doc
/// comment) — exactly the same "server wins" rule
/// `onboarding_flow_controller_pol57_test.dart` covers directly. These
/// derivation tests aren't testing THAT rule; they need the resync to
/// simply echo back whatever character/goal/nutrition this test already
/// seeded into the draft, so it isn't wiped out to null by a resync
/// against an empty fake server.
class _EchoingProfileRepository implements ProfileRepository {
  _EchoingProfileRepository(this._draft);
  final OnboardingDraft _draft;

  @override
  Future<UserExperienceProfile?> getExperienceProfile() async {
    if (_draft.characterVariant == null &&
        _draft.primaryGoal == null &&
        _draft.nutritionPersonalizationEnabled == null) {
      return null;
    }
    return UserExperienceProfile(
      characterVariant: _draft.characterVariant,
      primaryGoal: _draft.primaryGoal,
      nutritionPersonalizationEnabled: _draft.nutritionPersonalizationEnabled,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
  }

  @override
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) => throw UnimplementedError();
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

Future<ProviderContainer> _makeContainer({
  required OnboardingDraft draft,
  SessionData? session,
  HouseholdRepository? household,
  OnboardingPrerequisitesRepository? prerequisites,
  FinanceRepository? finance,
  ProfileRepository? profile,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      session != null
          ? sessionControllerProvider.overrideWith(
            () => _FixedSessionController(session),
          )
          : fakeSessionOverride,
      onboardingRepositoryProvider.overrideWithValue(
        FakeOnboardingRepository(),
      ),
      profileRepositoryProvider.overrideWithValue(
        profile ?? _EchoingProfileRepository(draft),
      ),
      householdRepositoryProvider.overrideWithValue(
        household ?? _FakeHouseholdRepository(),
      ),
      onboardingPrerequisitesRepositoryProvider.overrideWithValue(
        prerequisites ?? _FakePrerequisitesRepository(),
      ),
      financeRepositoryProvider.overrideWithValue(
        finance ?? _FakeFinanceRepository(),
      ),
      onboardingFlowProvider.overrideWith(
        () => _SeededController(
          OnboardingFlowState(step: OnboardingStep.welcome, draft: draft),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  final flowSub = container.listen(onboardingFlowProvider, (_, _) {});
  addTearDown(flowSub.close);
  final stageSub = container.listen(premiumOnboardingStageProvider, (_, _) {});
  addTearDown(stageSub.close);
  return container;
}

class _FixedSessionController extends SessionController {
  _FixedSessionController(this._session);
  final SessionData _session;
  @override
  Future<SessionData?> build() async => _session;
}

SessionData _sessionWithWorkspace(String workspaceId) => SessionData(
  userId: 1,
  email: 'test@example.com',
  displayName: 'Test User',
  workspaceId: workspaceId,
  workspaces: [
    const WorkspaceSummary(
      id: 'user-1-workspace',
      name: 'Personal',
      mode: 'single',
      memberId: 'm-1',
      isOwnerRole: true,
    ),
    WorkspaceSummary(
      id: workspaceId,
      name: 'WG',
      mode: workspaceId == 'user-1-workspace' ? 'single' : 'shared',
      memberId: 'm-2',
      isOwnerRole: false,
    ),
  ],
  accessToken: 'fake-access-token',
  refreshToken: 'fake-refresh-token',
);

void main() {
  group('PremiumOnboardingStage — "do not ask twice" derivation', () {
    test('an empty draft resumes at companion', () async {
      final container = await _makeContainer(draft: const OnboardingDraft());
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.companion);
    });

    test('character answered, goal missing -> primaryGoal', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.primaryGoal);
    });

    test(
      'character + goal answered, household missing -> householdReality',
      () async {
        final container = await _makeContainer(
          draft: const OnboardingDraft(
            characterVariant: CharacterVariant.neutral,
            primaryGoal: PrimaryGoal.eatBetter,
          ),
        );
        final stage = await container.read(
          premiumOnboardingStageProvider.future,
        );
        expect(stage, PremiumOnboardingStage.householdReality);
      },
    );

    test('solo household, budget not yet answered -> budget', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.budget);
    });

    test(
      'joinExisting cached but session is still on the personal workspace '
      '(join never actually completed) -> re-asks householdReality',
      () async {
        final container = await _makeContainer(
          draft: const OnboardingDraft(
            characterVariant: CharacterVariant.neutral,
            primaryGoal: PrimaryGoal.eatBetter,
            householdJoinChoice: HouseholdJoinChoice.joinExisting,
          ),
          session: _sessionWithWorkspace('user-1-workspace'),
        );
        final stage = await container.read(
          premiumOnboardingStageProvider.future,
        );
        expect(stage, PremiumOnboardingStage.householdReality);
      },
    );

    test('joinExisting confirmed by a genuinely non-personal active workspace '
        '-> skips budget entirely', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.joinExisting,
        ),
        session: _sessionWithWorkspace('joined-ws'),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.foodMode);
    });

    test('budget answered, dietary preference missing -> foodMode', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
          budgetStepAnswered: true,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.foodMode);
    });

    test('dietary preference chosen but not yet committed -> safety', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
          budgetStepAnswered: true,
          dietaryPreference: DietaryPreference.none,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.safety);
    });

    test(
      'dietary profile committed, nutrition gate unanswered -> nutritionGate',
      () async {
        final container = await _makeContainer(
          draft: const OnboardingDraft(
            characterVariant: CharacterVariant.neutral,
            primaryGoal: PrimaryGoal.eatBetter,
            householdJoinChoice: HouseholdJoinChoice.solo,
            budgetStepAnswered: true,
            dietaryPreference: DietaryPreference.none,
            dietaryProfileCommitted: true,
          ),
        );
        final stage = await container.read(
          premiumOnboardingStageProvider.future,
        );
        expect(stage, PremiumOnboardingStage.nutritionGate);
      },
    );

    test('nutrition explicitly declined -> skips the whole subflow, straight '
        'to inventoryGenesis', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
          budgetStepAnswered: true,
          dietaryPreference: DietaryPreference.none,
          dietaryProfileCommitted: true,
          nutritionPersonalizationEnabled: false,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.inventoryGenesis);
    });

    test(
      'nutrition enabled, body profile not yet valid -> bodyProfile',
      () async {
        final container = await _makeContainer(
          draft: const OnboardingDraft(
            characterVariant: CharacterVariant.neutral,
            primaryGoal: PrimaryGoal.eatBetter,
            householdJoinChoice: HouseholdJoinChoice.solo,
            budgetStepAnswered: true,
            dietaryPreference: DietaryPreference.none,
            dietaryProfileCommitted: true,
            nutritionPersonalizationEnabled: true,
          ),
        );
        final stage = await container.read(
          premiumOnboardingStageProvider.future,
        );
        expect(stage, PremiumOnboardingStage.bodyProfile);
      },
    );

    test('nutrition enabled, body profile valid but no confirmed baseline -> '
        'nutritionBaseline', () async {
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
          budgetStepAnswered: true,
          dietaryPreference: DietaryPreference.none,
          dietaryProfileCommitted: true,
          nutritionPersonalizationEnabled: true,
          age: 30,
          heightCm: 180,
          weightKg: 75,
          activityLevel: ActivityLevel.moderate,
          calculationSex: CalculationSex.male,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.nutritionBaseline);
    });

    test('every mandatory gate answered -> resumes at firstProof, never '
        'replays an already-answered gate', () async {
      final container = await _makeContainer(
        draft: OnboardingDraft(
          characterVariant: CharacterVariant.neutral,
          primaryGoal: PrimaryGoal.eatBetter,
          householdJoinChoice: HouseholdJoinChoice.solo,
          budgetStepAnswered: true,
          dietaryPreference: DietaryPreference.none,
          dietaryProfileCommitted: true,
          nutritionPersonalizationEnabled: true,
          age: 30,
          heightCm: 180,
          weightKg: 75,
          activityLevel: ActivityLevel.moderate,
          confirmedBaseline: const ConfirmedBaseline(
            dailyCalories: 2000,
            proteinG: 150,
            carbsG: 200,
            fatG: 60,
          ),
          inventoryGenesisStatus: InventoryGenesisStatus.skipped,
        ),
      );
      final stage = await container.read(premiumOnboardingStageProvider.future);
      expect(stage, PremiumOnboardingStage.firstProof);
    });
  });

  group('PremiumOnboardingStageController — forward/back navigation', () {
    test('goTo then goBack returns to the previous stage', () async {
      final container = await _makeContainer(draft: const OnboardingDraft());
      await container.read(premiumOnboardingStageProvider.future);
      final notifier = container.read(premiumOnboardingStageProvider.notifier);

      notifier.goTo(PremiumOnboardingStage.primaryGoal);
      expect(
        container.read(premiumOnboardingStageProvider).value,
        PremiumOnboardingStage.primaryGoal,
      );

      notifier.goBack();
      expect(
        container.read(premiumOnboardingStageProvider).value,
        PremiumOnboardingStage.companion,
      );
    });
  });

  group('OnboardingFlowController.confirmHouseholdReality', () {
    test('solo performs no network call', () async {
      final household = _FakeHouseholdRepository();
      final container = await _makeContainer(
        draft: const OnboardingDraft(),
        household: household,
      );
      final controller = container.read(onboardingFlowProvider.notifier);

      final ok = await controller.confirmHouseholdReality(
        HouseholdJoinChoice.solo,
      );

      expect(ok, isTrue);
      expect(household.setModeCallCount, 0);
      expect(
        container.read(onboardingFlowProvider).draft.householdJoinChoice,
        HouseholdJoinChoice.solo,
      );
    });

    test(
      'createShared performs the real HouseholdRepository.setMode(shared) write',
      () async {
        final household = _FakeHouseholdRepository();
        final container = await _makeContainer(
          draft: const OnboardingDraft(),
          household: household,
        );
        final controller = container.read(onboardingFlowProvider.notifier);

        final ok = await controller.confirmHouseholdReality(
          HouseholdJoinChoice.createShared,
        );

        expect(ok, isTrue);
        expect(household.setModeCallCount, 1);
        expect(household.lastMode, HouseholdMode.shared);
        expect(
          container.read(onboardingFlowProvider).draft.householdJoinChoice,
          HouseholdJoinChoice.createShared,
        );
      },
    );

    test(
      'a failed createShared write surfaces stepError and does not record the choice',
      () async {
        final household =
            _FakeHouseholdRepository()
              ..setModeError = const ApiException(message: 'Serverfehler');
        final container = await _makeContainer(
          draft: const OnboardingDraft(),
          household: household,
        );
        final controller = container.read(onboardingFlowProvider.notifier);

        final ok = await controller.confirmHouseholdReality(
          HouseholdJoinChoice.createShared,
        );

        expect(ok, isFalse);
        expect(
          container.read(onboardingFlowProvider).draft.householdJoinChoice,
          isNull,
        );
        expect(container.read(onboardingFlowProvider).stepError, isNotNull);
      },
    );
  });

  group(
    'OnboardingFlowController.commitDietaryProfileIfNeeded / setRestrictions',
    () {
      test(
        'commits preference + restrictions together via the single canonical PUT',
        () async {
          final prerequisites = _FakePrerequisitesRepository();
          final container = await _makeContainer(
            draft: const OnboardingDraft(),
            prerequisites: prerequisites,
          );
          final controller = container.read(onboardingFlowProvider.notifier);

          controller.setDietaryPreference(DietaryPreference.vegetarian);
          controller.setRestrictions(['Nüsse', 'Laktose']);
          final ok = await controller.commitDietaryProfileIfNeeded();

          expect(ok, isTrue);
          expect(prerequisites.saveDietaryProfileCallCount, 1);
          expect(prerequisites.lastPreference, DietaryPreference.vegetarian);
          expect(prerequisites.lastRestrictions, ['Nüsse', 'Laktose']);
          expect(
            container
                .read(onboardingFlowProvider)
                .draft
                .dietaryProfileCommitted,
            isTrue,
          );
        },
      );

      test(
        'an explicit "Keine" commits a genuinely empty restrictions list',
        () async {
          final prerequisites = _FakePrerequisitesRepository();
          final container = await _makeContainer(
            draft: const OnboardingDraft(),
            prerequisites: prerequisites,
          );
          final controller = container.read(onboardingFlowProvider.notifier);

          controller.setDietaryPreference(DietaryPreference.none);
          controller.setRestrictions(const []);
          final ok = await controller.commitDietaryProfileIfNeeded();

          expect(ok, isTrue);
          expect(prerequisites.lastRestrictions, isEmpty);
        },
      );

      test('returns false without a preference chosen yet', () async {
        final prerequisites = _FakePrerequisitesRepository();
        final container = await _makeContainer(
          draft: const OnboardingDraft(),
          prerequisites: prerequisites,
        );
        final controller = container.read(onboardingFlowProvider.notifier);

        final ok = await controller.commitDietaryProfileIfNeeded();

        expect(ok, isFalse);
        expect(prerequisites.saveDietaryProfileCallCount, 0);
      });
    },
  );

  group('OnboardingFlowController.commitBodyProfileIfNeeded', () {
    test('persists once every bound-valid field is present', () async {
      final prerequisites = _FakePrerequisitesRepository();
      final container = await _makeContainer(
        draft: const OnboardingDraft(
          age: 28,
          heightCm: 170,
          weightKg: 65,
          activityLevel: ActivityLevel.light,
          calculationSex: CalculationSex.male,
        ),
        prerequisites: prerequisites,
      );
      final controller = container.read(onboardingFlowProvider.notifier);

      final ok = await controller.commitBodyProfileIfNeeded();

      expect(ok, isTrue);
      expect(prerequisites.saveBodyProfileCallCount, 1);
    });

    test('refuses to persist an incomplete body profile', () async {
      final prerequisites = _FakePrerequisitesRepository();
      final container = await _makeContainer(
        draft: const OnboardingDraft(age: 28),
        prerequisites: prerequisites,
      );
      final controller = container.read(onboardingFlowProvider.notifier);

      final ok = await controller.commitBodyProfileIfNeeded();

      expect(ok, isFalse);
      expect(prerequisites.saveBodyProfileCallCount, 0);
    });
  });

  group('OnboardingFlowController.markBudgetStepAnswered', () {
    test(
      'records the Budget screen as visited without any network call',
      () async {
        final finance = _FakeFinanceRepository();
        final container = await _makeContainer(
          draft: const OnboardingDraft(),
          finance: finance,
        );
        final controller = container.read(onboardingFlowProvider.notifier);

        controller.markBudgetStepAnswered();

        expect(
          container.read(onboardingFlowProvider).draft.budgetStepAnswered,
          isTrue,
        );
      },
    );
  });

  group('PremiumOnboardingScreen — widget-level smoke test', () {
    testWidgets(
      'mounts real screens end to end and advances Companion -> Primary Goal',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final patched = _MutableEchoingProfileRepository();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            fakeSessionOverride,
            onboardingRepositoryProvider.overrideWithValue(
              FakeOnboardingRepository(),
            ),
            profileRepositoryProvider.overrideWithValue(patched),
            householdRepositoryProvider.overrideWithValue(
              _FakeHouseholdRepository(),
            ),
            onboardingPrerequisitesRepositoryProvider.overrideWithValue(
              _FakePrerequisitesRepository(),
            ),
            financeRepositoryProvider.overrideWithValue(
              _FakeFinanceRepository(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: PremiumOnboardingScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CompanionChoiceScreen), findsOneWidget);

        await tester.tap(find.text('Neutral'));
        await tester.pumpAndSettle();

        expect(find.byType(PrimaryGoalScreen), findsOneWidget);
        expect(find.text('Ich habe zu viel im Kopf.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

/// Mutable variant of [_EchoingProfileRepository] for the one widget test
/// above that actually taps through real screens (which call
/// `patchExperienceProfile`, not just read `getExperienceProfile`).
class _MutableEchoingProfileRepository implements ProfileRepository {
  UserExperienceProfile? _profile;

  @override
  Future<UserExperienceProfile?> getExperienceProfile() async => _profile;

  @override
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) async {
    final current = _profile;
    _profile = UserExperienceProfile(
      characterVariant: characterVariant ?? current?.characterVariant,
      primaryGoal: primaryGoal ?? current?.primaryGoal,
      nutritionPersonalizationEnabled:
          nutritionPersonalizationEnabled ??
          current?.nutritionPersonalizationEnabled,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    return _profile!;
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

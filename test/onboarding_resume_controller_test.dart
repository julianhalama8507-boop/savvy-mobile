import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/onboarding/data/onboarding_local_cache.dart';
import 'package:savvy/features/onboarding/data/onboarding_repository.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/onboarding/state/onboarding_status_controller.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_session_controller.dart';

/// SPEC-011C correction pass: [OnboardingRepository.completeOnboarding]
/// dropped its `OnboardingDraft` parameter (the endpoint never accepted a
/// body — see that method's doc comment), so this fake's signature is
/// updated to match. `implements OnboardingRepository` means this fake
/// would fail to *compile* against the old signature, not just fail at
/// runtime — exactly the kind of stale-interface breakage the CTO review
/// flagged (finding 5).
///
/// SPEC-011F: `generateInviteLink` was removed from the real repository
/// entirely (no invite/redemption domain exists anywhere in the app — see
/// that class's doc comment), so this fake drops the matching
/// `@override` for the same stale-interface-breakage reason.
class FakeOnboardingRepository implements OnboardingRepository {
  int completeCallCount = 0;
  int resetCallCount = 0;
  bool completeShouldFail = false;

  /// SPEC-028: when set, takes precedence over [completeShouldFail] and is
  /// thrown as-is — lets a test supply a real `ApiException` to exercise
  /// the `recoverable_error(flow: onboarding)` boundary, which
  /// [completeShouldFail]'s generic `Exception` deliberately cannot.
  Object? completeError;

  @override
  Future<OnboardingStatus> fetchStatus(String workspaceId) async =>
      const OnboardingStatus(hasCompletedOnboarding: false);

  @override
  Future<OnboardingStatus> completeOnboarding(String workspaceId) async {
    completeCallCount++;
    if (completeError != null) throw completeError!;
    if (completeShouldFail) {
      throw Exception('backend unreachable');
    }
    return const OnboardingStatus(hasCompletedOnboarding: true);
  }

  @override
  Future<void> resetDevState(String workspaceId) async {
    resetCallCount++;
  }

  int setActiveWorkspaceCallCount = 0;

  @override
  Future<OnboardingStatus> setActiveWorkspace(String workspaceId) async {
    setActiveWorkspaceCallCount++;
    return const OnboardingStatus(hasCompletedOnboarding: false);
  }
}

/// POL-57: `OnboardingFlowController.build()` now automatically schedules
/// `syncExperienceProfileFromServer()`, which reads `profileRepositoryProvider`
/// — every real (non-seeded) `onboardingFlowProvider` built anywhere in this
/// file therefore needs this provider overridden, or it would fall through
/// to the real `apiClientProvider` and attempt a genuine network call in a
/// unit test. Nothing in this file exercises the experience profile itself
/// (see `onboarding_flow_controller_pol57_test.dart` for that), so a
/// truthful "nothing set yet" (404 -> null) stand-in is all that's needed
/// here.
class NoExperienceProfileRepository implements ProfileRepository {
  @override
  Future<UserExperienceProfile?> getExperienceProfile() async => null;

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

Future<ProviderContainer> makeContainer(FakeOnboardingRepository repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      onboardingRepositoryProvider.overrideWithValue(repo),
      profileRepositoryProvider.overrideWithValue(
        NoExperienceProfileRepository(),
      ),
      fakeSessionOverride,
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);

  // P1-C root-cause fix (test harness only — independently reproduced and
  // proven for this provider too, same class as ai_controller_test.dart's
  // fix; see that file's identical comment and the P1-C report for the
  // controlled-experiment proof). `onboardingFlowProvider` is `AutoDispose`
  // by deliberate product design; a bare `container.read(...)` here
  // establishes no listener, so a test that `await`s across an event-loop
  // turn (e.g. `Future<void>.delayed(Duration.zero)`) with nothing keeping
  // the provider alive risks Riverpod disposing and silently recreating it
  // — the next read then sees a fresh state instead of the mutated one.
  // This retained listener reproduces what a real widget's `ref.watch`
  // does for the screen's lifetime, without changing production code.
  final subscription = container.listen(onboardingFlowProvider, (_, _) {});
  addTearDown(subscription.close);

  return container;
}

void main() {
  group('OnboardingFlowController — build() resume behavior', () {
    test('with no local cache, starts at the welcome cover screen', () async {
      final container = await makeContainer(FakeOnboardingRepository());

      final state = container.read(onboardingFlowProvider);

      expect(state.step, OnboardingStep.welcome);
      expect(state.draft.householdName, '');
    });

    test(
      'with a local cache present, resumes at the cached step/draft',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await OnboardingLocalCache(prefs).save(
          OnboardingStep.bodyProfile,
          const OnboardingDraft(
            householdName: 'Resumed WG',
            age: 29,
            heightCm: 178,
          ),
        );

        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            onboardingRepositoryProvider.overrideWithValue(
              FakeOnboardingRepository(),
            ),
            profileRepositoryProvider.overrideWithValue(
              NoExperienceProfileRepository(),
            ),
            fakeSessionOverride,
          ],
        );
        addTearDown(container.dispose);

        final state = container.read(onboardingFlowProvider);

        expect(state.step, OnboardingStep.bodyProfile);
        expect(state.draft.householdName, 'Resumed WG');
        expect(state.draft.age, 29);
        expect(state.draft.heightCm, 178);
      },
    );
  });

  group('OnboardingFlowController — write-through persistence (forward)', () {
    test('goNext() persists the new step to the local cache', () async {
      final container = await makeContainer(FakeOnboardingRepository());
      final controller = container.read(onboardingFlowProvider.notifier);
      controller.setHouseholdName('Meine WG'); // step1Valid
      controller.goNext(); // welcome -> setup (no network call leaving welcome)
      await Future<void>.delayed(
        Duration.zero,
      ); // let the fire-and-forget write land

      final prefs = await SharedPreferences.getInstance();
      final cached = OnboardingLocalCache(prefs).load();

      expect(cached, isNotNull);
      expect(cached!.step, OnboardingStep.setup);
      expect(cached.draft.householdName, 'Meine WG');
    });

    test(
      'finish() success clears the local cache — nothing left to resume',
      () async {
        final container = await makeContainer(FakeOnboardingRepository());
        final controller = container.read(onboardingFlowProvider.notifier);
        controller.setHouseholdName('Meine WG');
        controller.goNext();
        await Future<void>.delayed(Duration.zero);

        await controller.finish();

        final prefs = await SharedPreferences.getInstance();
        expect(OnboardingLocalCache(prefs).load(), isNull);
      },
    );

    test(
      'a failed finish() leaves the cache intact — nothing to resume was lost',
      () async {
        final repo = FakeOnboardingRepository()..completeShouldFail = true;
        final container = await makeContainer(repo);
        final controller = container.read(onboardingFlowProvider.notifier);
        controller.setHouseholdName('Meine WG');
        await Future<void>.delayed(Duration.zero);

        await controller.finish();

        final prefs = await SharedPreferences.getInstance();
        expect(
          OnboardingLocalCache(prefs).load(),
          isNotNull,
          reason: 'a failed submit must not silently wipe the resume cache',
        );
      },
    );

    test(
      'item J — a failed finish() does not represent onboarding as completed locally',
      () async {
        final repo = FakeOnboardingRepository()..completeShouldFail = true;
        final container = await makeContainer(repo);
        // Ensure OnboardingStatusController's build() (an AsyncNotifier) has
        // actually resolved before asserting against its state below —
        // otherwise a still-pending AsyncLoading could make this assertion
        // pass for the wrong reason.
        await container.read(onboardingStatusProvider.future);
        final controller = container.read(onboardingFlowProvider.notifier);
        controller.setHouseholdName('Meine WG');
        await Future<void>.delayed(Duration.zero);

        await controller.finish();

        // The gate (AppGate) reads onboardingStatusProvider, not the flow
        // controller's own state, to decide whether to show the dashboard.
        // A failed backend completion call must leave that status exactly
        // as it was — never optimistically flipped to "complete".
        final status = container.read(onboardingStatusProvider);
        expect(
          status.valueOrNull,
          isFalse,
          reason: 'a failed backend call must never be treated as success',
        );
        expect(container.read(onboardingFlowProvider).submitError, isNotNull);
      },
    );
  });

  group(
    'OnboardingFlowController — write-through persistence (backward) — finding 4',
    () {
      test(
        'goBack() also persists the new (earlier) step to the local cache',
        () async {
          final container = await makeContainer(FakeOnboardingRepository());
          final controller = container.read(onboardingFlowProvider.notifier);

          controller.setHouseholdName('Meine WG');
          controller.goNext(); // welcome -> setup
          await Future<void>.delayed(Duration.zero);

          controller.goBack(); // setup -> welcome
          await Future<void>.delayed(Duration.zero);

          final prefs = await SharedPreferences.getInstance();
          final cached = OnboardingLocalCache(prefs).load();

          expect(cached, isNotNull);
          expect(
            cached!.step,
            OnboardingStep.welcome,
            reason:
                'the CTO review found goBack() previously never wrote '
                'through to the resume cache at all, so a relaunch after '
                'navigating backward could resume at a step further along '
                'than the user actually was',
          );
        },
      );

      test(
        'a relaunch after forward-then-back resumes at the earlier step, not the later one',
        () async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              onboardingRepositoryProvider.overrideWithValue(
                FakeOnboardingRepository(),
              ),
              profileRepositoryProvider.overrideWithValue(
                NoExperienceProfileRepository(),
              ),
              fakeSessionOverride,
            ],
          );
          addTearDown(container.dispose);
          await container.read(sessionControllerProvider.future);

          final controller = container.read(onboardingFlowProvider.notifier);
          controller.setHouseholdName('Meine WG');
          controller.goNext(); // welcome -> setup
          await Future<void>.delayed(Duration.zero);
          controller.goBack(); // setup -> welcome
          await Future<void>.delayed(Duration.zero);

          // Simulate an app relaunch: a brand-new container reading the same
          // (now-persisted) SharedPreferences instance.
          final relaunchedContainer = ProviderContainer(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              onboardingRepositoryProvider.overrideWithValue(
                FakeOnboardingRepository(),
              ),
              profileRepositoryProvider.overrideWithValue(
                NoExperienceProfileRepository(),
              ),
              fakeSessionOverride,
            ],
          );
          addTearDown(relaunchedContainer.dispose);

          final resumedState = relaunchedContainer.read(onboardingFlowProvider);
          expect(resumedState.step, OnboardingStep.welcome);
        },
      );
    },
  );

  group(
    'OnboardingStatusController — dev reset also clears the local cache',
    () {
      test(
        'resetForDev() clears both backend state and the local cache',
        () async {
          final repo = FakeOnboardingRepository();
          final container = await makeContainer(repo);
          final controller = container.read(onboardingFlowProvider.notifier);
          controller.setHouseholdName('Alte Session');
          await Future<void>.delayed(Duration.zero);

          await container.read(onboardingStatusProvider.notifier).resetForDev();

          expect(repo.resetCallCount, 1);
          final prefs = await SharedPreferences.getInstance();
          expect(OnboardingLocalCache(prefs).load(), isNull);
        },
      );
    },
  );
}

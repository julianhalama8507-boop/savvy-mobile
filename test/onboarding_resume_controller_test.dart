import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/core/config/local_storage.dart';
import 'package:savvy/features/onboarding/data/onboarding_local_cache.dart';
import 'package:savvy/features/onboarding/data/onboarding_repository.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/onboarding/state/onboarding_status_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';

import 'support/fake_session_controller.dart';

class FakeOnboardingRepository implements OnboardingRepository {
  int completeCallCount = 0;
  int resetCallCount = 0;
  bool completeShouldFail = false;

  @override
  Future<OnboardingStatus> fetchStatus(String workspaceId) async =>
      const OnboardingStatus(hasCompletedOnboarding: false);

  @override
  Future<OnboardingStatus> completeOnboarding(
      String workspaceId, OnboardingDraft draft) async {
    completeCallCount++;
    if (completeShouldFail) {
      throw Exception('backend unreachable');
    }
    return const OnboardingStatus(hasCompletedOnboarding: true);
  }

  @override
  Future<String> generateInviteLink(String workspaceId) async =>
      'https://savvy.app/join/test';

  @override
  Future<void> resetDevState(String workspaceId) async {
    resetCallCount++;
  }
}

Future<ProviderContainer> makeContainer(FakeOnboardingRepository repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    onboardingRepositoryProvider.overrideWithValue(repo),
    fakeSessionOverride,
  ]);
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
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

    test('with a local cache present, resumes at the cached step/draft',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await OnboardingLocalCache(prefs).save(
        OnboardingStep.profile,
        const OnboardingDraft(householdName: 'Resumed WG', calorieGoal: 1800),
      );

      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        onboardingRepositoryProvider
            .overrideWithValue(FakeOnboardingRepository()),
        fakeSessionOverride,
      ]);
      addTearDown(container.dispose);

      final state = container.read(onboardingFlowProvider);

      expect(state.step, OnboardingStep.profile);
      expect(state.draft.householdName, 'Resumed WG');
      expect(state.draft.calorieGoal, 1800);
    });
  });

  group('OnboardingFlowController — write-through persistence', () {
    test('goNext() persists the new step to the local cache', () async {
      final container = await makeContainer(FakeOnboardingRepository());
      final controller = container.read(onboardingFlowProvider.notifier);
      controller.setHouseholdName('Meine WG'); // step1Valid
      controller.goNext(); // welcome -> setup
      await Future<void>.delayed(Duration.zero); // let the fire-and-forget write land

      final prefs = await SharedPreferences.getInstance();
      final cached = OnboardingLocalCache(prefs).load();

      expect(cached, isNotNull);
      expect(cached!.step, OnboardingStep.setup);
      expect(cached.draft.householdName, 'Meine WG');
    });

    test('finish() success clears the local cache — nothing left to resume',
        () async {
      final container = await makeContainer(FakeOnboardingRepository());
      final controller = container.read(onboardingFlowProvider.notifier);
      controller.setHouseholdName('Meine WG');
      controller.goNext();
      await Future<void>.delayed(Duration.zero);

      await controller.finish();

      final prefs = await SharedPreferences.getInstance();
      expect(OnboardingLocalCache(prefs).load(), isNull);
    });

    test('a failed finish() leaves the cache intact — nothing to resume was lost',
        () async {
      final repo = FakeOnboardingRepository()..completeShouldFail = true;
      final container = await makeContainer(repo);
      final controller = container.read(onboardingFlowProvider.notifier);
      controller.setHouseholdName('Meine WG');
      await Future<void>.delayed(Duration.zero);

      await controller.finish();

      final prefs = await SharedPreferences.getInstance();
      expect(OnboardingLocalCache(prefs).load(), isNotNull,
          reason: 'a failed submit must not silently wipe the resume cache');
    });
  });

  group('OnboardingStatusController — dev reset also clears the local cache',
      () {
    test('resetForDev() clears both backend state and the local cache',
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
    });
  });
}

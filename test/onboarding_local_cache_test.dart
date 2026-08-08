import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:savvy/features/onboarding/data/onboarding_local_cache.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';

/// SPEC-011B Phase 2 — the local onboarding resume cache is a UX helper
/// only. These tests assert exactly that boundary: it round-trips a draft
/// and a step, degrades to a cache miss on garbage input, and never claims
/// to know whether onboarding is actually complete (that question is never
/// even asked of this class — see its doc comment).
void main() {
  group('OnboardingDraft JSON round-trip (local-cache serialization)', () {
    test('fromJson(toJson(draft)) reproduces every field', () {
      const draft = OnboardingDraft(
        householdName: 'WG Sonnenallee',
        householdModel: HouseholdModel.wg,
        monthlyBudget: 250,
        dietaryPreference: DietaryPreference.vegan,
        calorieGoal: 1900,
        kickstartKeys: {'milk', 'eggs'},
      );

      final restored = OnboardingDraft.fromJson(draft.toJson());

      expect(restored.householdName, draft.householdName);
      expect(restored.householdModel, draft.householdModel);
      expect(restored.monthlyBudget, draft.monthlyBudget);
      expect(restored.dietaryPreference, draft.dietaryPreference);
      expect(restored.calorieGoal, draft.calorieGoal);
      expect(restored.kickstartKeys, draft.kickstartKeys);
    });

    test('missing/garbage fields fall back to safe defaults, never a crash', () {
      final restored = OnboardingDraft.fromJson(const {});

      expect(restored.householdName, '');
      expect(restored.householdModel, HouseholdModel.single);
      expect(restored.monthlyBudget, 400);
      expect(restored.calorieGoal, 2200);
      expect(restored.kickstartKeys, isEmpty);
    });
  });

  group('OnboardingLocalCache — save / load / clear', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('load() is null when nothing was ever saved', () async {
      final prefs = await SharedPreferences.getInstance();
      final cache = OnboardingLocalCache(prefs);

      expect(cache.load(), isNull);
    });

    test('save() then load() restores the exact step and draft', () async {
      final prefs = await SharedPreferences.getInstance();
      final cache = OnboardingLocalCache(prefs);
      const draft = OnboardingDraft(householdName: 'Casa', calorieGoal: 2000);

      await cache.save(OnboardingStep.profile, draft);
      final restored = cache.load();

      expect(restored, isNotNull);
      expect(restored!.step, OnboardingStep.profile);
      expect(restored.draft.householdName, 'Casa');
      expect(restored.draft.calorieGoal, 2000);
    });

    test('clear() removes both keys — load() misses again', () async {
      final prefs = await SharedPreferences.getInstance();
      final cache = OnboardingLocalCache(prefs);

      await cache.save(OnboardingStep.kickstart, const OnboardingDraft());
      await cache.clear();

      expect(cache.load(), isNull);
    });

    test('a malformed cache entry is a miss, not a crash', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('onboarding_resume_step_v1', 'profile');
      await prefs.setString('onboarding_resume_draft_v1', 'not valid json {{{');
      final cache = OnboardingLocalCache(prefs);

      expect(cache.load(), isNull);
    });

    test('an unknown step name is a miss, not a crash', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('onboarding_resume_step_v1', 'some_future_step');
      await prefs.setString('onboarding_resume_draft_v1', '{}');
      final cache = OnboardingLocalCache(prefs);

      expect(cache.load(), isNull);
    });
  });
}

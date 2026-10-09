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
///
/// SPEC-011C correction pass: `calorieGoal` no longer exists — replaced by
/// the real body-profile/goal fields. `dietaryPreference` and `goalType`
/// now default to `null`, never an invented `none`/`health` (finding 3),
/// and every numeric body-profile field is genuinely nullable end-to-end
/// (finding 2). `baselinePreview`/`confirmedBaseline` are deliberately
/// excluded from the cached JSON — see `OnboardingDraft.toJson`'s doc
/// comment — so they are not asserted to round-trip here.
void main() {
  group('OnboardingDraft JSON round-trip (local-cache serialization)', () {
    test('fromJson(toJson(draft)) reproduces every cached field', () {
      const draft = OnboardingDraft(
        householdName: 'WG Sonnenallee',
        householdModel: HouseholdModel.wg,
        monthlyBudget: 250,
        dietaryPreference: DietaryPreference.vegan,
        restrictions: ['nuts', 'lactose'],
        age: 34,
        heightCm: 172.5,
        weightKg: 68.0,
        activityLevel: ActivityLevel.active,
        goalType: GoalType.weightChange,
        weightChangeRateKgPerWeek: -0.4,
        householdJoinChoice: HouseholdJoinChoice.createShared,
        inventoryGenesisStatus: InventoryGenesisStatus.skipped,
        kickstartKeys: {'milk', 'eggs'},
      );

      final restored = OnboardingDraft.fromJson(draft.toJson());

      expect(restored.householdName, draft.householdName);
      expect(restored.householdModel, draft.householdModel);
      expect(restored.monthlyBudget, draft.monthlyBudget);
      expect(restored.dietaryPreference, draft.dietaryPreference);
      expect(restored.restrictions, draft.restrictions);
      expect(restored.age, draft.age);
      expect(restored.heightCm, draft.heightCm);
      expect(restored.weightKg, draft.weightKg);
      expect(restored.activityLevel, draft.activityLevel);
      expect(restored.goalType, draft.goalType);
      expect(restored.weightChangeRateKgPerWeek, draft.weightChangeRateKgPerWeek);
      expect(restored.householdJoinChoice, draft.householdJoinChoice);
      expect(restored.inventoryGenesisStatus, draft.inventoryGenesisStatus);
      expect(restored.kickstartKeys, draft.kickstartKeys);
    });

    test('a draft with nothing chosen yet round-trips as all-null, not invented values', () {
      const draft = OnboardingDraft();
      final restored = OnboardingDraft.fromJson(draft.toJson());

      expect(restored.monthlyBudget, isNull);
      expect(restored.dietaryPreference, isNull);
      expect(restored.goalType, isNull);
      expect(restored.age, isNull);
      expect(restored.heightCm, isNull);
      expect(restored.weightKg, isNull);
      expect(restored.activityLevel, isNull);
      expect(restored.restrictions, isEmpty);
      expect(restored.householdJoinChoice, isNull);
      expect(restored.inventoryGenesisStatus, isNull);
    });

    test('missing/garbage fields fall back to safe defaults, never a crash', () {
      final restored = OnboardingDraft.fromJson(const {});

      expect(restored.householdName, '');
      expect(restored.householdModel, HouseholdModel.single);
      // POL-57: no `?? 400` fallback any more — a cache entry with no
      // monthly_budget restores as genuinely null.
      expect(restored.monthlyBudget, isNull);
      expect(restored.dietaryPreference, isNull);
      expect(restored.goalType, isNull);
      expect(restored.age, isNull);
      expect(restored.heightCm, isNull);
      expect(restored.weightKg, isNull);
      expect(restored.activityLevel, isNull);
      expect(restored.restrictions, isEmpty);
      expect(restored.kickstartKeys, isEmpty);
    });

    test('an unrecognized dietary_preference/goal_type string is a null, never a fabricated default', () {
      final restored = OnboardingDraft.fromJson(const {
        'dietary_preference': 'some_future_value',
        'goal_type': 'some_future_value',
      });

      expect(restored.dietaryPreference, isNull);
      expect(restored.goalType, isNull);
    });

    test(
      'POL-57: characterVariant/primaryGoal/nutritionPersonalizationEnabled '
      'are never written to the cached JSON at all — the backend '
      'experience-profile stays the only source of truth for them',
      () {
        const draft = OnboardingDraft(
          characterVariant: CharacterVariant.poldi,
          primaryGoal: PrimaryGoal.eatBetter,
          nutritionPersonalizationEnabled: true,
        );

        final json = draft.toJson();

        expect(json.containsKey('character_variant'), isFalse);
        expect(json.containsKey('primary_goal'), isFalse);
        expect(json.containsKey('nutrition_personalization_enabled'), isFalse);

        // A restore from that same JSON (as a relaunch would do) therefore
        // never resurrects them either — proving the cache genuinely cannot
        // be a source of truth for these three fields, only a real sync
        // from the backend can (see
        // OnboardingFlowController.syncExperienceProfileFromServer).
        final restored = OnboardingDraft.fromJson(json);
        expect(restored.characterVariant, isNull);
        expect(restored.primaryGoal, isNull);
        expect(restored.nutritionPersonalizationEnabled, isNull);
      },
    );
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
      const draft = OnboardingDraft(householdName: 'Casa', age: 41, heightCm: 165, weightKg: 60);

      await cache.save(OnboardingStep.bodyProfile, draft);
      final restored = cache.load();

      expect(restored, isNotNull);
      expect(restored!.step, OnboardingStep.bodyProfile);
      expect(restored.draft.householdName, 'Casa');
      expect(restored.draft.age, 41);
      expect(restored.draft.heightCm, 165);
      expect(restored.draft.weightKg, 60);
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

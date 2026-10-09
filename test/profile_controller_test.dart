import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/profile/data/profile_repository.dart';
import 'package:savvy/features/profile/models/profile_models.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';

/// SPEC-015A — ProfileController: parallel load, truthful 404-as-null
/// handling (distinct from a real failure), and derived staleness.
///
/// No network: a fake repository is injected via provider override,
/// mirroring the pattern in `test/calories_controller_test.dart`.
class FakeProfileRepository implements ProfileRepository {
  AuthUser user = const AuthUser(id: 1, email: 'test@example.com', displayName: 'Test User');
  BodyProfile? bodyProfile;
  DietaryProfile? dietaryProfile;
  NutritionBaseline? nutritionBaseline;

  Object? failBodyProfileWith;
  int getCurrentUserCallCount = 0;
  int updateDisplayNameCallCount = 0;

  @override
  Future<AuthUser> getCurrentUser() async {
    getCurrentUserCallCount++;
    return user;
  }

  @override
  Future<AuthUser> updateDisplayName(String displayName) async {
    updateDisplayNameCallCount++;
    user = AuthUser(id: user.id, email: user.email, displayName: displayName);
    return user;
  }

  @override
  Future<BodyProfile?> getBodyProfile() async {
    final err = failBodyProfileWith;
    if (err != null) throw err;
    return bodyProfile;
  }

  @override
  Future<BodyProfile> putBodyProfile({
    required int age,
    required double heightCm,
    required double weightKg,
    required ActivityLevel activityLevel,
    required CalculationSex calculationSex,
  }) async {
    bodyProfile = BodyProfile(
      age: age,
      heightCm: heightCm,
      weightKg: weightKg,
      activityLevel: activityLevel,
      calculationSex: calculationSex,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    return bodyProfile!;
  }

  @override
  Future<DietaryProfile?> getDietaryProfile() async => dietaryProfile;

  @override
  Future<DietaryProfile> putDietaryProfile({
    required DietaryPreference dietaryPreference,
    required List<String> restrictions,
  }) async {
    dietaryProfile = DietaryProfile(
      dietaryPreference: dietaryPreference,
      restrictions: restrictions,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    return dietaryProfile!;
  }

  @override
  Future<NutritionBaseline?> getNutritionBaseline() async => nutritionBaseline;

  @override
  Future<NutritionBaselinePreview> calculateNutritionBaseline({
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
  }) =>
      throw UnimplementedError();

  @override
  Future<NutritionBaseline> confirmNutritionBaseline({
    required NutritionBaselinePreview preview,
    required GoalType goalType,
    double? weightChangeRateKgPerWeek,
    int calorieAdjustmentKcal = 0,
  }) =>
      throw UnimplementedError();

  UserExperienceProfile? experienceProfile;

  @override
  Future<UserExperienceProfile?> getExperienceProfile() async => experienceProfile;

  @override
  Future<UserExperienceProfile> patchExperienceProfile({
    CharacterVariant? characterVariant,
    PrimaryGoal? primaryGoal,
    bool? nutritionPersonalizationEnabled,
  }) async {
    final current = experienceProfile;
    experienceProfile = UserExperienceProfile(
      characterVariant: characterVariant ?? current?.characterVariant,
      primaryGoal: primaryGoal ?? current?.primaryGoal,
      nutritionPersonalizationEnabled:
          nutritionPersonalizationEnabled ?? current?.nutritionPersonalizationEnabled,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    return experienceProfile!;
  }
}

ProviderContainer _makeContainer(FakeProfileRepository repo) {
  final container = ProviderContainer(overrides: [
    profileRepositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('ProfileController — parallel load with truthful absence', () {
    test('loads user + null sections when nothing has ever been set', () async {
      final repo = FakeProfileRepository();
      final container = _makeContainer(repo);

      final state = await container.read(profileControllerProvider.future);

      expect(state.user.displayName, 'Test User');
      expect(state.bodyProfile, isNull);
      expect(state.dietaryProfile, isNull);
      expect(state.nutritionBaseline, isNull);
      expect(repo.getCurrentUserCallCount, 1);
    });

    test('a real (non-404) failure on one section fails the whole load', () async {
      final repo = FakeProfileRepository()
        ..failBodyProfileWith = const ApiException(message: 'Server down', statusCode: 500);
      final container = _makeContainer(repo);

      await expectLater(
        container.read(profileControllerProvider.future),
        throwsA(isA<ApiException>()),
      );
    });

    test('refresh() re-fetches all four sections', () async {
      final repo = FakeProfileRepository();
      final container = _makeContainer(repo);
      await container.read(profileControllerProvider.future);

      repo.bodyProfile = BodyProfile(
        age: 30,
        heightCm: 175,
        weightKg: 75,
        activityLevel: ActivityLevel.moderate,
        calculationSex: CalculationSex.male,
        updatedAt: '2026-01-01T00:00:00+00:00',
      );
      await container.read(profileControllerProvider.notifier).refresh();

      final state = container.read(profileControllerProvider).value!;
      expect(state.bodyProfile, isNotNull);
      expect(repo.getCurrentUserCallCount, 2);
    });
  });

  group('ProfileController — derived baseline staleness (never persisted)', () {
    test('stale when body profile was updated after the baseline was confirmed', () async {
      final repo = FakeProfileRepository()
        ..bodyProfile = BodyProfile(
          age: 30,
          heightCm: 175,
          weightKg: 80,
          activityLevel: ActivityLevel.moderate,
          calculationSex: CalculationSex.male,
          updatedAt: '2026-02-01T00:00:00+00:00',
        )
        ..nutritionBaseline = const NutritionBaseline(
          dailyCalories: 2200,
          proteinG: 165,
          carbsG: 220,
          fatG: 73,
          source: 'calculated',
          goalType: GoalType.health,
          weightChangeRateKgPerWeek: null,
          calculatedAt: '2026-01-01T00:00:00+00:00',
          confirmedAt: '2026-01-01T00:00:00+00:00',
        );
      final container = _makeContainer(repo);

      final state = await container.read(profileControllerProvider.future);
      expect(state.isBaselineStale, isTrue);
    });

    test('not stale when the baseline was confirmed after the body profile', () async {
      final repo = FakeProfileRepository()
        ..bodyProfile = BodyProfile(
          age: 30,
          heightCm: 175,
          weightKg: 80,
          activityLevel: ActivityLevel.moderate,
          calculationSex: CalculationSex.male,
          updatedAt: '2026-01-01T00:00:00+00:00',
        )
        ..nutritionBaseline = const NutritionBaseline(
          dailyCalories: 2200,
          proteinG: 165,
          carbsG: 220,
          fatG: 73,
          source: 'calculated',
          goalType: GoalType.health,
          weightChangeRateKgPerWeek: null,
          calculatedAt: '2026-02-01T00:00:00+00:00',
          confirmedAt: '2026-02-01T00:00:00+00:00',
        );
      final container = _makeContainer(repo);

      final state = await container.read(profileControllerProvider.future);
      expect(state.isBaselineStale, isFalse);
    });

    test('not stale when there is no confirmed baseline at all', () async {
      final repo = FakeProfileRepository()
        ..bodyProfile = BodyProfile(
          age: 30,
          heightCm: 175,
          weightKg: 80,
          activityLevel: ActivityLevel.moderate,
          calculationSex: CalculationSex.male,
          updatedAt: '2026-01-01T00:00:00+00:00',
        );
      final container = _makeContainer(repo);

      final state = await container.read(profileControllerProvider.future);
      expect(state.isBaselineStale, isFalse);
    });
  });

  group('ProfileRepository 404-vs-failure contract sanity (DioException passthrough)', () {
    test('a fake repository can distinguish a connection error from absence', () async {
      final repo = FakeProfileRepository()
        ..failBodyProfileWith = DioException(
          requestOptions: RequestOptions(path: '/users/me/body-profile'),
        );
      final container = _makeContainer(repo);

      await expectLater(
        container.read(profileControllerProvider.future),
        throwsA(anything),
      );
    });
  });
}

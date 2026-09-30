import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/models/recipe_models.dart';
import 'package:savvy/features/recipes/state/recipes_controller.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';

/// Audit fix: planning a meal from a recipe must not leave Today stale —
/// the same "propagate to the rest of the app" rule the Weekly Planner
/// already follows.
class _FakeRecipesRepository extends Fake implements RecipesRepository {
  int planCalls = 0;
  Object? failWith;

  @override
  Future<void> planMealForRecipe(
    String workspaceId, {
    required String recipeId,
    required DateTime date,
    required String slot,
    required String name,
    required int servings,
    required double kcal,
    required double proteinG,
    required double carbsG,
    required double fatG,
  }) async {
    planCalls++;
    if (failWith != null) throw failWith!;
  }
}

const _recipe = Recipe(
  id: 'recipe-1',
  workspaceId: 'ws-plan-meal',
  ownerId: null,
  ownerName: null,
  visibilityTag: 'household',
  name: 'Nudeln',
  servings: 2,
  ingredients: [],
  defaultKcal: 480,
  defaultProteinG: 14,
  defaultCarbsG: 85,
  defaultFatG: 9,
);

Future<(ProviderContainer, _FakeRecipesRepository, FakeTodayRepository)>
_make() async {
  final recipes = _FakeRecipesRepository();
  final today = FakeTodayRepository();
  final container = ProviderContainer(
    overrides: [
      recipesRepositoryProvider.overrideWithValue(recipes),
      shoppingRepositoryProvider.overrideWithValue(FakeShoppingRepository()),
      todayRepositoryProvider.overrideWithValue(today),
      activeWorkspaceIdProvider.overrideWithValue('ws-plan-meal'),
      activeUserIdProvider.overrideWithValue(1),
      householdSnapshotProvider.overrideWithValue(
        Household.soloFallback('ws-plan-meal', 1),
      ),
      availabilityControllerProvider.overrideWith(
        FakeAvailabilityController.new,
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(todayControllerProvider.future);
  return (container, recipes, today);
}

Future<void> _plan(ProviderContainer c) => c
    .read(recipesControllerProvider.notifier)
    .planMealForRecipe(
      _recipe,
      date: DateTime(2026, 10, 1),
      slot: 'dinner',
      servings: 2,
      kcal: 960,
      proteinG: 28,
      carbsG: 170,
      fatG: 18,
    );

void main() {
  test('a successful plan refreshes Today', () async {
    final (container, recipes, today) = await _make();
    final before = today.fetchCount;

    await _plan(container);

    expect(recipes.planCalls, 1);
    expect(today.fetchCount, greaterThan(before));
  });

  test('a failed plan refreshes nothing and surfaces the error', () async {
    final (container, recipes, today) = await _make();
    recipes.failWith = StateError('boom');
    final before = today.fetchCount;

    await expectLater(_plan(container), throwsStateError);

    expect(today.fetchCount, before);
  });
}

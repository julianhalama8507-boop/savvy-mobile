import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/domain_sync.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/household/data/household_repository.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/meals/data/meals_repository.dart';
import 'package:savvy/features/meals/models/meal_plan_models.dart';
import 'package:savvy/features/meals/state/weekly_plan_controller.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/widgets/purchase_line_edit_sheet.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/models/recipe_models.dart';
import 'package:savvy/features/recipes/state/recipes_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/data/shopping_repository.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';
import 'package:savvy/features/shopping/state/shopping_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'reserve_profiles_screen_test.dart' show FakeShoppingRepository;
import 'support/fake_availability_controller.dart';
import 'support/northstar_fixtures.dart' show FakeNorthstarRepository;

/// M0 (Sprint 3B-1): the legacy Shopping list is `autoDispose` and read by one
/// live UI only (the purchase line edit sheet's "matches your list" pills).
/// `syncAllDomains` / planning a recipe used to refresh it unconditionally,
/// which CREATES it and builds it twice (4 legacy GETs) when nobody listens.
/// These tests pin the guard (`ref.exists`) and, just as important, that every
/// surface that DOES show data is still refreshed.

/// Counts the legacy reads (`/prioritized` and `/plan`) and serves a mutable
/// list, so a test can change "the backend" between two refreshes.
class _CountingShoppingRepository extends FakeShoppingRepository {
  int prioritizedCalls = 0;
  int planCalls = 0;
  List<ShoppingItem> items = [];

  int get legacyGets => prioritizedCalls + planCalls;

  @override
  Future<List<ShoppingItem>> fetchPrioritized(String workspaceId) async {
    prioritizedCalls++;
    return List.of(items);
  }

  @override
  Future<ShoppingPlanSummary> fetchPlan(String workspaceId,
      {int days = 7}) async {
    planCalls++;
    return ShoppingPlanSummary.fromJson(const {});
  }
}

/// Anything the other domains' controllers call throws inside their guarded
/// `refresh()`, so no test touches a network.
class _SilentInventoryRepository extends Fake implements InventoryRepository {}

class _SilentFinanceRepository extends Fake implements FinanceRepository {}

class _SilentHouseholdRepository extends Fake implements HouseholdRepository {}

ShoppingItem _listItem(String name) => ShoppingItem.fromJson({
      'id': 7,
      'workspace_id': 'ws-guard',
      'user_id': 1,
      'item_name': name,
      'category': '📦 Sonstiges',
      'amount': 1.0,
      'unit': 'Stk',
      'est_price': 1.0,
      'reason': 'manual',
      'price_per_unit': 1.0,
      'checked': false,
      'required_amount': 1.0,
    });

/// Lets a test call `syncAllDomains` with a real [Ref].
final _syncProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => syncAllDomains(ref),
);

class _Harness {
  _Harness({
    required this.shopping,
    required this.today,
    required this.northstar,
    required this.container,
  });

  final _CountingShoppingRepository shopping;
  final FakeTodayRepository today;
  final FakeNorthstarRepository northstar;
  final ProviderContainer container;

  Future<void> sync() => container.read(_syncProvider)();
}

Future<_Harness> _harness({
  List<Override> extra = const [],
}) async {
  final shopping = _CountingShoppingRepository();
  final today = FakeTodayRepository();
  final northstar = FakeNorthstarRepository();
  final container = ProviderContainer(overrides: [
    shoppingRepositoryProvider.overrideWithValue(shopping),
    todayRepositoryProvider.overrideWithValue(today),
    northstarShoppingRepositoryProvider.overrideWithValue(northstar),
    inventoryRepositoryProvider.overrideWithValue(_SilentInventoryRepository()),
    financeRepositoryProvider.overrideWithValue(_SilentFinanceRepository()),
    householdRepositoryProvider.overrideWithValue(_SilentHouseholdRepository()),
    activeWorkspaceIdProvider.overrideWithValue('ws-guard'),
    activeUserIdProvider.overrideWithValue(1),
    householdSnapshotProvider.overrideWithValue(
      Household.soloFallback('ws-guard', 1),
    ),
    availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
    ...extra,
  ]);
  addTearDown(container.dispose);
  await container.read(todayControllerProvider.future);
  return _Harness(
    shopping: shopping,
    today: today,
    northstar: northstar,
    container: container,
  );
}

class _FakeRecipesRepository extends Fake implements RecipesRepository {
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
  }) async {}
}

const _recipe = Recipe(
  id: 'recipe-1',
  workspaceId: 'ws-guard',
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

Future<void> _planRecipe(ProviderContainer c) => c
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

class _FakeMealsRepository extends Fake implements MealsRepository {
  @override
  Future<WeeklyPlanResult> generateWeeklyPlan(
    String workspaceId, {
    required WeeklyPlanMode mode,
    required WeeklyPlanDietary dietary,
    DateTime? startDate,
  }) async =>
      WeeklyPlanResult(
        created: [
          MealPlanItem(
            id: 'meal-1',
            date: DateTime(2026, 9, 29),
            slot: 'dinner',
            name: 'Nudeln',
            recipeId: 'recipe-1',
            servings: 1,
            status: 'pending',
            plannedKcal: 480,
          ),
        ],
        conflicts: const [],
        recipeIdsUsed: const ['recipe-1'],
      );
}

void main() {
  group('syncAllDomains', () {
    test('without a legacy list consumer: no legacy GETs at all', () async {
      final h = await _harness();

      await h.sync();

      expect(h.shopping.legacyGets, 0,
          reason: 'nobody reads the legacy list, so it must not be created '
              'and built just to be refreshed');
    });

    test('still refreshes every other surface (Today, resident Northstar)',
        () async {
      final h = await _harness();
      // The Northstar shopping controller is resident, like the World Card.
      h.container.listen(northstarShoppingControllerProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      final todayBefore = h.today.fetchCount;
      final northstarBefore = h.northstar.fetchedScopes.length;

      await h.sync();

      expect(h.today.fetchCount, greaterThan(todayBefore));
      expect(h.northstar.fetchedScopes.length, greaterThan(northstarBefore),
          reason: 'the projection the user sees must keep converging');
    });

    test('with a resident legacy list (a consumer is showing it): refreshed',
        () async {
      final h = await _harness();
      h.container.listen(shoppingControllerProvider, (_, _) {});
      await h.container.read(shoppingControllerProvider.future);
      final before = h.shopping.legacyGets;
      h.shopping.items = [_listItem('Hafermilch')];

      await h.sync();

      expect(h.shopping.legacyGets, greaterThan(before));
      expect(
        h.container.read(shoppingControllerProvider).valueOrNull?.items,
        hasLength(1),
        reason: 'the resident list must pick up the change',
      );
    });

    test('the legacy mutation flows keep refreshing the legacy list '
        '(Quick Add runs sync from inside the controller)', () async {
      final h = await _harness();
      h.container.listen(shoppingControllerProvider, (_, _) {});
      await h.container.read(shoppingControllerProvider.future);
      final before = h.shopping.prioritizedCalls;

      await h.container.read(shoppingControllerProvider.notifier).addManualItem(
            itemName: 'Hafermilch',
            category: '📦 Sonstiges',
            amount: 2,
            unit: 'l',
            estPrice: 3.5,
          );

      expect(h.shopping.prioritizedCalls, greaterThan(before));
    });

    test('a legacy mutation flow still works with NO listener '
        '(the controller exists while it runs)', () async {
      final h = await _harness();

      await h.container.read(shoppingControllerProvider.notifier).addManualItem(
            itemName: 'Hafermilch',
            category: '📦 Sonstiges',
            amount: 2,
            unit: 'l',
            estPrice: 3.5,
          );

      expect(h.shopping.legacyGets, greaterThan(0),
          reason: 'unchanged behaviour: the mutation re-syncs everything');
    });
  });

  group('planning a recipe', () {
    test('without a legacy list consumer: Today refreshed, no legacy GETs',
        () async {
      final h = await _harness(extra: [
        recipesRepositoryProvider.overrideWithValue(_FakeRecipesRepository()),
      ]);
      final todayBefore = h.today.fetchCount;

      await _planRecipe(h.container);

      expect(h.today.fetchCount, greaterThan(todayBefore));
      expect(h.shopping.legacyGets, 0);
    });

    test('with a resident legacy list: refreshed as before', () async {
      final h = await _harness(extra: [
        recipesRepositoryProvider.overrideWithValue(_FakeRecipesRepository()),
      ]);
      h.container.listen(shoppingControllerProvider, (_, _) {});
      await h.container.read(shoppingControllerProvider.future);
      final before = h.shopping.legacyGets;

      await _planRecipe(h.container);

      expect(h.shopping.legacyGets, greaterThan(before));
    });
  });

  group('Weekly Planner', () {
    test('still refreshes Today, applies the plan and updates the resident '
        'Northstar projection', () async {
      final h = await _harness(extra: [
        mealsRepositoryProvider.overrideWithValue(_FakeMealsRepository()),
      ]);
      h.container.listen(weeklyPlanControllerProvider, (_, _) {});
      h.container.listen(northstarShoppingControllerProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      final todayBefore = h.today.fetchCount;
      final northstarBefore = h.northstar.fetchedScopes.length;

      await h.container.read(weeklyPlanControllerProvider.notifier).generate(
            mode: WeeklyPlanMode.fresh,
            dietary: WeeklyPlanDietary.none,
          );

      expect(h.container.read(weeklyPlanControllerProvider).error, isNull);
      expect(h.shopping.applyPlanCalls, isNotEmpty,
          reason: 'apply-plan is unchanged by M0');
      expect(h.today.fetchCount, greaterThan(todayBefore));
      expect(h.northstar.fetchedScopes.length, greaterThan(northstarBefore),
          reason: 'the Northstar list must still update after planning');
    });
  });

  group('purchase line edit sheet (the one live consumer)', () {
    testWidgets('an open sheet keeps its "matches your list" pills current '
        'after a sync', (tester) async {
      tester.view.physicalSize = const Size(900, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final h = await _harness();
      const line = PurchaseDraftLine(
        id: 'l1',
        source: PurchaseLineSource.manual,
        itemName: 'Hafermilch',
        amount: 1,
        unit: 'Stk',
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showEditLineSheet(context, line),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('PASST ZU DEINER EINKAUFSLISTE'), findsNothing);

      // The backend now has a matching open entry; a domain sync happens
      // while the sheet is open (e.g. after another action).
      h.shopping.items = [_listItem('Hafermilch')];
      await h.sync();
      await tester.pumpAndSettle();

      expect(find.text('PASST ZU DEINER EINKAUFSLISTE'), findsOneWidget);
      expect(find.text('Hafermilch'), findsWidgets);
    });
  });
}

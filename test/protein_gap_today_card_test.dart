import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/models/auth_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/recipes/data/recipes_repository.dart';
import 'package:savvy/features/recipes/data/starter_catalog_cache.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/today/widgets/next_best_action_card.dart';

import 'support/fake_recipes.dart';
import 'support/nested_overrides.dart';
import 'support/route_log.dart';

/// Today's `nutrition_gap` card: the CTA is "Passendes Meal finden" and it
/// opens Recipes in protein-resolution mode with the backend's own
/// `remaining_protein_g` — a generic Nutrition dead end only remains when
/// that structured fact is missing.
class _TodayRepo implements TodayRepository {
  int acceptCount = 0;

  /// Raw `plan` rows returned by `fetchToday` (Today's own meal plan).
  List<Map<String, dynamic>> plan = const [];

  @override
  Future<TodayResponse> fetchToday(
    String workspaceId, {
    Set<TodayContext> context = const {},
    bool busy = false,
  }) async => TodayResponse.fromJson({
    'workspace_id': workspaceId,
    'date': '2026-09-29',
    'day_state': 'AFTERNOON',
    'recommendation': {
      'plan_id': null,
      'slot': null,
      'recipe': null,
      'reason': null,
    },
    'next_best_action': null,
    'tiles': <dynamic>[],
    'macros': {
      'total': 1200.0,
      'goal': 2400,
      'remaining': 1200.0,
      'pct': 50.0,
      'over': false,
      'carbs': 100.0,
      'protein': 60.0,
      'fat': 40.0,
      'carbs_goal': 250,
      'protein_goal': 140,
      'fat_goal': 70,
    },
    'plan': plan,
  });

  @override
  Future<TodayActionEventResult> recordShown(
    String workspaceId,
    NextBestAction action, {
    required String idempotencyKey,
  }) async =>
      const TodayActionEventResult(id: 1, eventType: 'shown', exposureId: 'x');

  @override
  Future<TodayActionAcceptResult> accept(
    String workspaceId,
    String exposureId,
    NextBestAction action,
  ) async {
    acceptCount++;
    return const TodayActionAcceptResult(accepted: true, completed: false);
  }

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();
  @override
  Future<TodayActionEventResult> replaced(
    String workspaceId,
    String exposureId,
  ) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> dismiss(
    String workspaceId,
    String exposureId,
    DismissReason reason,
  ) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> snooze(
    String workspaceId,
    String exposureId,
    SnoozeWindow window,
  ) => throw UnimplementedError();
  @override
  Future<TodayActionEventResult> sendFeedback(
    String workspaceId,
    String exposureId, {
    required bool positive,
  }) => throw UnimplementedError();
}

NextBestAction _gap({
  double? remainingProteinG = 58,
  List<String> contextEffects = const [],
  NextBestActionType type = NextBestActionType.nutritionGap,
}) => NextBestAction(
  type: type,
  title: '58 g Protein offen',
  reason: 'Dein heutiges Proteinziel ist noch deutlich offen.',
  reasonFacts: NextBestActionReasonFacts(remainingProteinG: remainingProteinG),
  action: const NextBestActionActionPayload(
    destination: NextBestActionDestination.nutrition,
    itemIds: [],
  ),
  recommendationFingerprint: 'fp-gap',
  contextEffects: contextEffects,
);

void main() {
  late _TodayRepo today;
  late FakeRecipesRepository recipes;
  late ProviderContainer container;

  setUp(() {
    today = _TodayRepo();
    recipes = FakeRecipesRepository(
      recipes: [
        testRecipe(
          id: 's-fit',
          name: 'Skyr-Bowl',
          ingredients: const [('Skyr', 300, 'g')],
          kcal: 380,
          protein: 55,
        ),
      ],
      catalog: [
        testStarter(key: 'huhn', name: 'Hähnchen-Reis-Pfanne', protein: 42),
      ],
    );
  });

  final routeLog = RouteLog();

  Future<void> pumpCard(WidgetTester tester, NextBestAction action) async {
    container = ProviderContainer(
      overrides: [
        todayRepositoryProvider.overrideWithValue(today),
        recipesRepositoryProvider.overrideWithValue(recipes),
        starterCatalogCacheProvider.overrideWithValue(InMemoryStarterCatalogCache()),
        activeWorkspaceIdProvider.overrideWithValue('ws-gap'),
        profileControllerProvider.overrideWith(_NoDietProfile.new),
        ...nestedScreenOverrides(kitchen: false),
      ],
    );
    addTearDown(container.dispose);
    // Load Today (and keep it alive) so the card can read the canonical
    // macros/plan.
    container.listen(todayControllerProvider, (_, _) {});
    await container.read(todayControllerProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorObservers: [routeLog],
          home: Scaffold(
            body: NextBestActionCard(action: action, dayState: 'AFTERNOON'),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder byKey(String key) => find.byKey(ValueKey(key));

  group('CTA', () {
    testWidgets('a protein gap offers "Passendes Meal finden", not a generic '
        '"Öffnen"', (tester) async {
      await pumpCard(tester, _gap());

      expect(find.text('Passendes Meal finden'), findsOneWidget);
      expect(find.text('Öffnen'), findsNothing);
    });

    testWidgets('without the structured fact the old "Öffnen" → Nutrition '
        'behaviour remains (nothing truthful to resolve)', (tester) async {
      await pumpCard(tester, _gap(remainingProteinG: null));

      expect(find.text('Öffnen'), findsOneWidget);
      expect(find.text('Passendes Meal finden'), findsNothing);

      await tester.tap(find.text('Öffnen'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(routeLog.openedNutrition, isTrue);
      expect(byKey('protein-gap-panel'), findsNothing);
    });

    testWidgets('other candidate types keep "Öffnen"', (tester) async {
      await pumpCard(
        tester,
        const NextBestAction(
          type: NextBestActionType.expiry,
          title: 'Magerquark heute verbrauchen',
          reason: 'Läuft morgen ab.',
          reasonFacts: NextBestActionReasonFacts(count: 1),
          action: NextBestActionActionPayload(
            destination: NextBestActionDestination.kitchen,
            itemIds: [1],
          ),
          recommendationFingerprint: 'fp-expiry',
        ),
      );

      expect(find.text('Öffnen'), findsOneWidget);
    });
  });

  group('routing', () {
    testWidgets('tapping the CTA records "accepted" and opens Recipes in '
        'protein mode with the backend\'s remaining protein', (tester) async {
      await pumpCard(tester, _gap(remainingProteinG: 58.4));

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      expect(today.acceptCount, 1);
      expect(find.text('Noch etwa 58 g Protein offen'), findsOneWidget);
      expect(byKey('protein-gap-panel'), findsOneWidget);
      // Not a generic tab switch to Nutrition.
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });

    testWidgets('the whole-card tap is navigation-only: it opens the same '
        'resolution but never records accepted', (tester) async {
      await pumpCard(tester, _gap());

      await tester.tap(find.byType(NextBestActionCard));
      await tester.pumpAndSettle();

      expect(today.acceptCount, 0);
      expect(byKey('protein-gap-panel'), findsOneWidget);
    });

    testWidgets('opening the resolution imports and plans nothing', (
      tester,
    ) async {
      await pumpCard(tester, _gap());

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      expect(recipes.importedKeys, isEmpty);
      expect(recipes.plannedMeals, isEmpty);
      expect(recipes.createCalls, isEmpty);
    });

    testWidgets('the resolution shows the real best saved recipe for that '
        'gap', (tester) async {
      await pumpCard(tester, _gap(remainingProteinG: 58));

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      // 55 g is the closest real snapshot to the 58 g gap.
      expect(
        find.descendant(
          of: byKey('protein-gap-best'),
          matching: find.text('Skyr-Bowl'),
        ),
        findsOneWidget,
      );
    });
  });

  group('data from Today flows into the resolution', () {
    testWidgets('a pending planned meal for today is recognised and shown '
        'first (no second plan is suggested)', (tester) async {
      today.plan = [
        {
          'id': 'plan-1',
          'date': '2026-09-29',
          'slot': 'dinner',
          'recipe_id': 's-fit',
          'status': 'pending',
          // 380 kcal == the recipe's per-serving kcal -> exactly 1 serving.
          'planned_kcal': 380,
        },
      ];
      await pumpCard(tester, _gap(remainingProteinG: 58));

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      final best = byKey('protein-gap-best');
      expect(
        find.descendant(
          of: best,
          matching: find.text('Heute schon eingeplant'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: best, matching: find.text('Zu Heute')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: best,
          matching: find.text('Für Mahlzeit einplanen'),
        ),
        findsNothing,
      );
    });
  });

  group('context', () {
    testWidgets('"Kein Kochen" (from the decision\'s own context_effects) → '
        'no dish to cook is proposed', (tester) async {
      await pumpCard(tester, _gap(contextEffects: const ['no_cooking_active']));

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      expect(byKey('protein-gap-no-cooking'), findsOneWidget);
      expect(byKey('protein-gap-best'), findsNothing);
      expect(byKey('protein-gap-log-meal'), findsOneWidget);
    });

    testWidgets('"Unterwegs" behaves the same', (tester) async {
      await pumpCard(tester, _gap(contextEffects: const ['away_active']));

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      expect(byKey('protein-gap-no-cooking'), findsOneWidget);
      expect(byKey('protein-gap-best'), findsNothing);
    });

    testWidgets('with no context active, the concrete meal IS offered', (
      tester,
    ) async {
      await pumpCard(tester, _gap());

      await tester.tap(find.text('Passendes Meal finden'));
      await tester.pumpAndSettle();

      expect(byKey('protein-gap-no-cooking'), findsNothing);
      expect(byKey('protein-gap-best'), findsOneWidget);
    });
  });
}

class _NoDietProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => const ProfileState(
    user: AuthUser(id: 1, email: 't@example.com', displayName: 'T'),
    bodyProfile: null,
    dietaryProfile: null,
    nutritionBaseline: null,
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/capture/capture_navigation.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/shopping_world_card.dart';
import 'package:savvy/features/shopping/state/northstar_shopping_controller.dart';
import 'package:savvy/features/shopping/state/shopping_today_consistency.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'support/northstar_fixtures.dart';
import 'support/northstar_meal_fixtures.dart';

/// The meal -> Shopping contradiction is fixed in the BACKEND domain (the
/// shortfall of a planned recipe IS Shopping demand). The client therefore
/// only has to converge: after a meal change the Shopping projection is
/// re-read, and the client-side mismatch detector is a guard, never a second
/// source of truth that could invent rows.

ProviderContainer _container({
  required FakeNorthstarRepository shopping,
  required FakeMealRepository meals,
}) {
  final container = ProviderContainer(
    overrides: [
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      northstarShoppingRepositoryProvider.overrideWithValue(shopping),
      northstarMealRepositoryProvider.overrideWithValue(meals),
      todayRepositoryProvider.overrideWithValue(FakeDoneTodayRepository()),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 6, 18),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(northstarShoppingControllerProvider, (_, _) {});
  container.listen(northstarMealControllerProvider, (_, _) {});
  return container;
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

NorthstarShoppingProjection _projection(List<Map<String, dynamic>> items) =>
    NorthstarShoppingProjection.fromJson(projectionJson(items: items));

void main() {
  group('Shopping converges after meal and capture changes', () {
    test('a meal Refresh re-reads the Shopping projection', () async {
      final shopping = FakeNorthstarRepository();
      final container = _container(
        shopping: shopping,
        meals: FakeMealRepository(),
      );
      await _settle();
      final before = shopping.fetchedScopes.length;

      await container
          .read(northstarMealControllerProvider.notifier)
          .refreshMeal();
      await _settle();

      expect(shopping.fetchedScopes.length, greaterThan(before));
    });

    test(
      'a meal Edit that is applied re-reads the Shopping projection',
      () async {
        final shopping = FakeNorthstarRepository();
        final container = _container(
          shopping: shopping,
          meals: FakeMealRepository(),
        );
        await _settle();
        final before = shopping.fetchedScopes.length;

        final result = await container
            .read(northstarMealControllerProvider.notifier)
            .editMeal(
              changes: const [
                MealEditChange.quantity(position: 0, quantity: 80),
              ],
              mode: MealEditMode.oneTime,
            );
        await _settle();

        expect(result?.status, MealEditStatus.applied);
        expect(shopping.fetchedScopes.length, greaterThan(before));
      },
    );

    test('completing a meal re-reads the Shopping projection', () async {
      final shopping = FakeNorthstarRepository();
      final container = _container(
        shopping: shopping,
        meals: FakeMealRepository(),
      );
      await _settle();
      final before = shopping.fetchedScopes.length;

      await container.read(northstarMealControllerProvider.notifier).markDone();
      await _settle();

      expect(shopping.fetchedScopes.length, greaterThan(before));
    });

    test('a confirmed purchase capture re-reads Shopping demand', () async {
      final shopping = FakeNorthstarRepository();
      final container = _container(
        shopping: shopping,
        meals: FakeMealRepository(),
      );
      await _settle();
      final before = shopping.fetchedScopes.length;

      await refreshAfterCapture(container);

      expect(shopping.fetchedScopes.length, greaterThan(before));
    });

    test(
      'nothing is spun up for a refresh: a closed Shopping card is not created',
      () async {
        final shopping = FakeNorthstarRepository();
        final container = ProviderContainer(
          overrides: [
            activeWorkspaceIdProvider.overrideWithValue('ws-1'),
            northstarShoppingRepositoryProvider.overrideWithValue(shopping),
          ],
        );
        addTearDown(container.dispose);

        await refreshAfterCapture(container);

        expect(shopping.fetchedScopes, isEmpty);
      },
    );
  });

  group('the Flutter mismatch detector is only a guard', () {
    test(
      'it reports the contradiction (for telemetry / debug) without altering anything',
      () {
        final empty = _projection(const []);
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const ['Reis'],
            projection: empty,
          ),
          isTrue,
        );
        expect(empty.items, isEmpty, reason: 'the detector never adds a row');
      },
    );

    testWidgets(
      'the Shopping card renders exactly the backend projection - never an invented row',
      (tester) async {
        final shopping =
            FakeNorthstarRepository(); // backend says: nothing needed
        final container = _container(
          shopping: shopping,
          meals: FakeMealRepository(),
        );
        // Even when the detector fires, the card shows only the projection.
        expect(
          shoppingContradictsToday(
            missingIngredientNames: const ['Reis', 'Milch', 'Eier'],
            projection: _projection(const []),
          ),
          isTrue,
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: Padding(
                  padding: EdgeInsets.all(16),
                  child: ShoppingWorldCard(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Heute benötigt: keine Zutaten'), findsOneWidget);
        expect(find.byKey(const Key('shopping-compact-empty')), findsOneWidget);
        expect(find.text('Reis'), findsNothing);
        expect(find.text('Milch'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'when the backend DOES report the shortfall the same card shows it',
      (tester) async {
        final shopping =
            FakeNorthstarRepository()
              ..onFetch =
                  (scope) async => projectionJson(
                    scope: scope.wire,
                    items: [
                      projectionItemJson(
                        key: 'reis:g',
                        name: 'Reis',
                        urgency: 'today',
                      ),
                      projectionItemJson(
                        key: 'milch:l',
                        name: 'Milch',
                        urgency: 'today',
                        buy: 1,
                        unit: 'l',
                      ),
                    ],
                  );
        final container = _container(
          shopping: shopping,
          meals: FakeMealRepository(),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: Padding(
                  padding: EdgeInsets.all(16),
                  child: ShoppingWorldCard(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Heute benötigt: 2 Zutaten'), findsOneWidget);
        expect(find.text('Reis'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}

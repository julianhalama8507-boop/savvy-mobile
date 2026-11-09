import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_surface_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'support/northstar_meal_fixtures.dart';

void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeMealRepository repo, {
  FakeDoneTodayRepository? today,
  int hour = 18,
  Size size = const Size(390, 900),
  double textScale = 1,
  Widget? child,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      northstarMealRepositoryProvider.overrideWithValue(repo),
      todayRepositoryProvider.overrideWithValue(
        today ?? FakeDoneTodayRepository(),
      ),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      dailyCalorieTargetProvider.overrideWithValue(2600),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 6, hour),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, c) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: c!,
            ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child ?? const MealSurfaceCard(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
  return container;
}

void main() {
  group('models', () {
    test('parse a full meal and keep unknown values null', () {
      final meal = MealCard.fromJson(
        mealJson(
          totalMinutes: null,
          instructions: null,
          instructionsStatus: 'none',
        ),
      );
      expect(meal.totalMinutes, isNull);
      expect(meal.prepMinutes, isNull);
      expect(meal.cookMinutes, isNull);
      expect(meal.instructions, isNull);
      expect(meal.instructionsStatus, InstructionsStatus.none);
      expect(meal.lines.first.canBeSwapped, isTrue);
      expect(meal.lines[1].canBeSwapped, isFalse);
    });

    test('malformed payloads throw instead of inventing defaults', () {
      expect(
        () => MealCard.fromJson({...mealJson(), 'slot': 'snack'}),
        throwsFormatException,
      );
      expect(
        () => MealCard.fromJson({...mealJson(), 'lines': null}),
        throwsFormatException,
      );
      expect(
        () => MealCard.fromJson({
          ...mealJson(),
          'instructions': [1, 2],
        }),
        throwsFormatException,
      );
      expect(
        () => MealCard.fromJson({...mealJson(), 'instructions_status': 'x'}),
        throwsFormatException,
      );
      expect(
        () => MealEditResult.fromJson({'status': 'weird', 'meal': null}),
        throwsFormatException,
      );
    });

    test('edit changes serialize exactly', () {
      expect(
        const MealEditChange.quantity(position: 1, quantity: 80).toJson(),
        {'type': 'quantity', 'position': 1, 'quantity': 80.0},
      );
      expect(
        const MealEditChange.swap(
          position: 0,
          replacementProductKey: 'quinoa',
        ).toJson(),
        {'type': 'swap', 'position': 0, 'replacement_product_key': 'quinoa'},
      );
    });

    test(
      'initial slot follows the time of day (presentation default only)',
      () {
        expect(
          initialMealSlot(DateTime(2026, 1, 1, 8)),
          MealSlotKind.breakfast,
        );
        expect(initialMealSlot(DateTime(2026, 1, 1, 13)), MealSlotKind.lunch);
        expect(initialMealSlot(DateTime(2026, 1, 1, 19)), MealSlotKind.dinner);
      },
    );
  });

  group('Meal Surface', () {
    uiTest(
      'shows the concrete meal: quantities, units, cook time, instructions',
      (tester) async {
        final repo = FakeMealRepository();
        await _pump(tester, repo);
        expect(find.byKey(const Key('meal-surface-card')), findsOneWidget);
        expect(find.text('Essen dinner'), findsOneWidget);
        expect(find.text('100 g'), findsOneWidget);
        expect(find.text('150 g'), findsOneWidget);
        expect(find.text('Salz (optional)'), findsOneWidget);
        expect(find.text('Kochdauer: 30 Min'), findsOneWidget);
        expect(
          find.text('Üblich: 17:30–21:00 Uhr'),
          findsOneWidget,
          reason:
              'no calendar data: an honest slot window, never an exact or calendar-claimed time',
        );
        // B4-04: the compact card carries NO preparation steps...
        expect(find.text('Kochen.'), findsNothing);
        expect(find.byKey(const Key('meal-more-steps')), findsOneWidget);
        expect(repo.ensured, ['dinner']); // only the selected slot is decided
      },
    );

    uiTest('the fullscreen view carries the complete instructions', (
      tester,
    ) async {
      await _pump(tester, FakeMealRepository());
      await tester.tap(find.byKey(const Key('meal-more-steps')));
      await tester.pumpAndSettle();
      expect(find.text('Kochen.'), findsOneWidget);
      expect(find.byKey(const Key('meal-collapse-button')), findsOneWidget);
      // The actions are pinned below the scroll area, not inside it.
      expect(find.byKey(const Key('meal-pinned-actions')), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsOneWidget);
    });

    uiTest('unknown cook time is stated, never invented', (tester) async {
      final repo =
          FakeMealRepository()
            ..onEnsure =
                (slot) => slotJson(slot, meal: mealJson(totalMinutes: null));
      await _pump(tester, repo);
      expect(find.text('Kochdauer unbekannt'), findsOneWidget);
      expect(find.textContaining('Min'), findsNothing);
    });

    uiTest('instructions are withheld after a swap and when none exist', (
      tester,
    ) async {
      final swapped =
          FakeMealRepository()
            ..onEnsure =
                (slot) => slotJson(
                  slot,
                  meal: mealJson(
                    instructions: null,
                    instructionsStatus: 'unavailable_after_swap',
                  ),
                );
      await _pump(tester, swapped);
      expect(
        find.byKey(const Key('meal-instructions-unavailable')),
        findsOneWidget,
      );
      expect(find.text('Kochen.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));

      final none =
          FakeMealRepository()
            ..onEnsure =
                (slot) => slotJson(
                  slot,
                  meal: mealJson(
                    instructions: null,
                    instructionsStatus: 'none',
                  ),
                );
      await _pump(tester, none);
      expect(find.byKey(const Key('meal-instructions-none')), findsOneWidget);
    });

    uiTest('a slot without a meal explains why, honestly', (tester) async {
      final repo =
          FakeMealRepository()
            ..onEnsure = (slot) => slotJson(slot, reason: 'no_eligible_recipe');
      await _pump(tester, repo);
      expect(find.byKey(const Key('meal-unavailable')), findsOneWidget);
      expect(find.textContaining('kein passendes Rezept'), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsNothing);
    });

    uiTest(
      'switching Breakfast / Lunch / Dinner keeps one card and swaps the content',
      (tester) async {
        final repo = FakeMealRepository();
        await _pump(tester, repo);
        await tester.tap(find.byKey(const Key('meal-slot-lunch')));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('meal-surface-card')), findsOneWidget);
        expect(find.text('Essen lunch'), findsOneWidget);
        expect(find.text('Essen dinner'), findsNothing);
        await tester.tap(find.byKey(const Key('meal-slot-dinner')));
        await tester.pump();
        expect(find.text('Essen dinner'), findsOneWidget);
        expect(repo.ensured, [
          'dinner',
          'lunch',
        ], reason: 'a loaded slot is not decided twice');
      },
    );

    uiTest('opens on the slot of the current time of day', (tester) async {
      final repo = FakeMealRepository();
      await _pump(tester, repo, hour: 8);
      expect(repo.ensured, ['breakfast']);
      expect(find.text('Essen breakfast'), findsOneWidget);
    });

    uiTest('Refresh sends the seen variant and shows the new meal', (
      tester,
    ) async {
      final repo = FakeMealRepository();
      await _pump(tester, repo);
      await tester.tap(find.byKey(const Key('meal-refresh-button')));
      await tester.pump();
      await tester.pump();
      expect(repo.refreshes.single, (
        planId: 'plan-dinner',
        expected: 'variant-1',
      ));
      expect(find.text('Neues Essen'), findsOneWidget);
    });

    uiTest('Refresh without an alternative tells the user and keeps the meal', (
      tester,
    ) async {
      final repo =
          FakeMealRepository()
            ..onRefresh =
                (planId) => {
                  'status': 'no_alternative',
                  'meal': mealJson(planId: planId, name: 'Essen dinner'),
                };
      await _pump(tester, repo);
      await tester.tap(find.byKey(const Key('meal-refresh-button')));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Gerade gibt es keine andere passende Idee.'),
        findsOneWidget,
      );
      expect(find.text('Essen dinner'), findsOneWidget);
    });

    uiTest('Done completes the meal once and moves on to the next slot', (
      tester,
    ) async {
      final repo = FakeMealRepository();
      final today = FakeDoneTodayRepository();
      var doneReturned = false;
      repo.onDay =
          () => dayJson([
            slotJson('breakfast'),
            slotJson('lunch'),
            slotJson(
              'dinner',
              meal:
                  doneReturned
                      ? mealJson(
                        planId: 'plan-dinner',
                        status: 'done',
                        name: 'Essen dinner',
                      )
                      : null,
            ),
          ]);
      await _pump(tester, repo, today: today, hour: 8);
      doneReturned = true;
      await tester.tap(find.byKey(const Key('meal-done-button')));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(today.done, ['plan-breakfast']);
      // moved on to lunch, which was decided now
      expect(repo.ensured, ['breakfast', 'lunch']);
      expect(find.text('Essen lunch'), findsOneWidget);
    });

    uiTest('a completed meal offers no further actions', (tester) async {
      final repo =
          FakeMealRepository()
            ..onDay =
                () => dayJson([
                  slotJson('breakfast'),
                  slotJson('lunch'),
                  slotJson(
                    'dinner',
                    meal: mealJson(status: 'done', name: 'Gegessen'),
                  ),
                ]);
      await _pump(tester, repo);
      expect(find.byKey(const Key('meal-done-label')), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsNothing);
      expect(find.byKey(const Key('meal-edit-button')), findsNothing);
      expect(find.byKey(const Key('meal-refresh-button')), findsNothing);
    });

    uiTest('a load failure offers a retry and does not show fake content', (
      tester,
    ) async {
      final repo =
          FakeMealRepository()..onDay = () => throw StateError('offline');
      await _pump(tester, repo);
      expect(find.byKey(const Key('meal-slot-error')), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsNothing);
    });

    uiTest('meal prep follow-up portions are labelled', (tester) async {
      final repo =
          FakeMealRepository()
            ..onEnsure =
                (slot) =>
                    slotJson(slot, meal: mealJson(preparedFrom: 'plan-0'));
      await _pump(tester, repo);
      expect(find.byKey(const Key('meal-prep-badge')), findsOneWidget);
    });
  });

  group('Edit', () {
    Future<void> openEdit(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('meal-edit-button')));
      await tester.pumpAndSettle();
    }

    uiTest(
      'a quantity change asks once, then sends a one-time edit with the seen variant',
      (tester) async {
        final repo = FakeMealRepository();
        await _pump(tester, repo);
        await openEdit(tester);
        await tester.tap(find.byKey(const Key('meal-edit-line-0')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('meal-edit-quantity-0')),
          '80',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('meal-edit-apply')));
        await tester.pumpAndSettle();
        expect(find.text('Wie soll die Änderung gelten?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('meal-edit-one-time')));
        await tester.pumpAndSettle();
        expect(repo.edits, hasLength(1));
        expect(repo.edits.single.mode, MealEditMode.oneTime);
        expect(repo.edits.single.changes, [
          {'type': 'quantity', 'position': 0, 'quantity': 80.0},
        ]);
        expect(repo.edits.single.confirmLimited, isFalse);
        expect(find.text('Änderung gilt für dieses Essen.'), findsOneWidget);
      },
    );

    uiTest('permanent saves the user version', (tester) async {
      final repo = FakeMealRepository();
      await _pump(tester, repo);
      await openEdit(tester);
      await tester.tap(find.byKey(const Key('meal-edit-line-0')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('meal-edit-quantity-0')),
        '90',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('meal-edit-apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('meal-edit-permanent')));
      await tester.pumpAndSettle();
      expect(repo.edits.single.mode, MealEditMode.permanent);
      expect(find.text('Deine Version ist gespeichert.'), findsOneWidget);
    });

    uiTest(
      'a swap uses derived candidates and a limited swap needs the explicit confirmation',
      (tester) async {
        final repo =
            FakeMealRepository()
              ..candidates = const [
                SwapCandidate(
                  productKey: 'quinoa',
                  displayName: 'Quinoa',
                  requiresConfirmation: true,
                ),
              ]
              ..onEdit =
                  (call) =>
                      call == 1
                          ? {
                            'status': 'confirmation_required',
                            'reason': 'limited_swap_needs_confirmation',
                            'meal': mealJson(),
                            'permanent_variant_id': null,
                          }
                          : {
                            'status': 'applied',
                            'reason': null,
                            'meal': mealJson(
                              name: 'Quinoa-Pfanne',
                              variantId: 'variant-9',
                            ),
                            'permanent_variant_id': null,
                          };
        await _pump(tester, repo);
        await openEdit(tester);
        await tester.tap(find.byKey(const Key('meal-edit-line-0')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('meal-edit-candidate-quinoa')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('meal-edit-apply')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('meal-edit-one-time')));
        await tester.pumpAndSettle();
        expect(find.text('Eingeschränkt austauschbar'), findsOneWidget);
        expect(repo.edits.single.confirmLimited, isFalse);
        await tester.tap(find.byKey(const Key('meal-edit-confirm-limited')));
        await tester.pumpAndSettle();
        expect(repo.edits, hasLength(2));
        expect(repo.edits.last.confirmLimited, isTrue);
        expect(
          repo.edits.last.changes.single['replacement_product_key'],
          'quinoa',
        );
        expect(find.text('Quinoa-Pfanne'), findsOneWidget);
      },
    );

    uiTest('a rejected edit shows the reason and keeps the sheet open', (
      tester,
    ) async {
      final repo =
          FakeMealRepository()
            ..onEdit =
                (call) => {
                  'status': 'rejected',
                  'reason': 'nutrition_reference_required',
                  'meal': mealJson(),
                  'permanent_variant_id': null,
                };
      await _pump(tester, repo);
      await openEdit(tester);
      await tester.tap(find.byKey(const Key('meal-edit-line-1')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('meal-edit-quantity-1')),
        '100',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('meal-edit-apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('meal-edit-one-time')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('meal-edit-error')), findsOneWidget);
      expect(find.textContaining('keine Nährwerte hinterlegt'), findsOneWidget);
      expect(find.byKey(const Key('meal-edit-apply')), findsOneWidget);
    });

    uiTest(
      'a line that cannot be swapped says so and offers only the quantity',
      (tester) async {
        final repo = FakeMealRepository();
        await _pump(tester, repo);
        await openEdit(tester);
        await tester.tap(find.byKey(const Key('meal-edit-line-1')));
        await tester.pumpAndSettle();
        expect(
          find.text('Diese Zutat lässt sich nicht ersetzen.'),
          findsOneWidget,
        );
      },
    );

    uiTest('no change selected means nothing can be applied', (tester) async {
      final repo = FakeMealRepository();
      await _pump(tester, repo);
      await openEdit(tester);
      final apply = tester.widget<FilledButton>(
        find.byKey(const Key('meal-edit-apply')),
      );
      expect(apply.onPressed, isNull);
      expect(repo.edits, isEmpty);
    });
  });

  group('Fullscreen', () {
    uiTest(
      'is the same data in a bigger layout: no second fetch, all lines and steps',
      (tester) async {
        final repo =
            FakeMealRepository()
              ..onEnsure =
                  (slot) => slotJson(
                    slot,
                    meal: mealJson(
                      instructions: ['Eins.', 'Zwei.', 'Drei.', 'Vier.'],
                      lines: [
                        for (var i = 0; i < 7; i++)
                          lineJson(position: i, key: 'z$i', name: 'Zutat $i'),
                      ],
                    ),
                  );
        await _pump(tester, repo);
        expect(
          find.text('Zutat 4'),
          findsNothing,
        ); // compact card shows 4 lines
        expect(find.text('+3 weitere im Vollbild'), findsOneWidget);
        final fetchesBefore = (repo.dayFetches, repo.ensured.length);

        await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
        await tester.pumpAndSettle();
        expect(find.text('Zutat 6'), findsOneWidget);
        expect(find.text('Vier.'), findsOneWidget);
        expect((repo.dayFetches, repo.ensured.length), fetchesBefore);
      },
    );
  });

  group('layout', () {
    for (final scale in [1.0, 2.0]) {
      uiTest('320x568 at text scale $scale: no overflow, actions reachable', (
        tester,
      ) async {
        final repo = FakeMealRepository();
        await _pump(tester, repo, size: const Size(320, 568), textScale: scale);
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.byKey(const Key('meal-done-button')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final rect = tester.getRect(find.byKey(const Key('meal-done-button')));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(tester.takeException(), isNull);
      });
    }

    uiTest('reduced motion: switching and refresh work', (tester) async {
      final repo = FakeMealRepository();
      await _pump(
        tester,
        repo,
        child: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const MealSurfaceCard(),
        ),
      );
      await tester.tap(find.byKey(const Key('meal-slot-lunch')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Essen lunch'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

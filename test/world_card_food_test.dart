import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/models/availability_models.dart';
import 'package:savvy/features/meals/northstar/scheduling/meal_time_recommender.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/food_world_card.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_surface_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'support/northstar_meal_fixtures.dart';

class _PendingMealRepository extends FakeMealRepository {
  @override
  Future<MealDay> fetchDay(String workspaceId, String date) =>
      Completer<MealDay>().future;
}

Future<ProviderContainer> _pumpFood(
  WidgetTester tester,
  FakeMealRepository repo, {
  int hour = 18,
  int? dailyTarget = 2600,
  Size size = const Size(390, 844),
  double textScale = 1,
  DateTime Function()? clock,
  List<RawAvailabilityEventFact>? calendar,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      northstarMealRepositoryProvider.overrideWithValue(repo),
      todayRepositoryProvider.overrideWithValue(FakeDoneTodayRepository()),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      dailyCalorieTargetProvider.overrideWithValue(dailyTarget),
      // Hermetic: calendar facts are injected (null = no reliable calendar).
      mealCalendarEventsProvider.overrideWith((ref, day) async => calendar),
      mealSurfaceClockProvider.overrideWithValue(
        clock ?? () => DateTime(2026, 10, 6, hour),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: const Scaffold(
          body: Padding(padding: EdgeInsets.all(16), child: FoodWorldCard()),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
  return container;
}

void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

void main() {
  group('meal slot windows (pure)', () {
    test(
      'deterministic boundaries: breakfast < 11:00 <= lunch < 16:00 <= dinner',
      () {
        DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 6, h, m);
        expect(initialMealSlot(at(0)), MealSlotKind.breakfast);
        expect(initialMealSlot(at(10, 59)), MealSlotKind.breakfast);
        expect(initialMealSlot(at(11)), MealSlotKind.lunch);
        expect(initialMealSlot(at(15, 59)), MealSlotKind.lunch);
        expect(initialMealSlot(at(16)), MealSlotKind.dinner);
        expect(initialMealSlot(at(23, 59)), MealSlotKind.dinner);
        expect(lunchStartHour, 11);
        expect(dinnerStartHour, 16);
      },
    );
  });

  group('daily calorie share (pure)', () {
    test('rounds to the nearest 5 percentage points', () {
      int? share(double kcal, num target) =>
          dailyCalorieSharePercent(mealKcal: kcal, dailyTargetKcal: target);
      expect(share(140, 1000), 15, reason: '14 % -> 15 %');
      expect(share(120, 1000), 10, reason: '12 % -> 10 %');
      expect(share(125, 1000), 15, reason: '12.5 % rounds up');
      expect(share(650, 2600), 25);
      expect(share(10, 1000), 0, reason: '1 % is nearest to 0 %');
      expect(share(3000, 2000), 150, reason: 'above the target stays honest');
    });

    test('unknown, null, zero or non-finite inputs never produce a number', () {
      int? share(double? kcal, num? target) =>
          dailyCalorieSharePercent(mealKcal: kcal, dailyTargetKcal: target);
      expect(share(null, 2000), isNull);
      expect(share(650, null), isNull);
      expect(share(650, 0), isNull);
      expect(share(650, -2000), isNull);
      expect(share(0, 2000), isNull);
      expect(share(-5, 2000), isNull);
      expect(share(double.nan, 2000), isNull);
      expect(share(650, double.infinity), isNull);
    });
  });

  group('Food World Card', () {
    uiTest('keeps the three meal-slot controls and the "Dein Essen" title', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      expect(find.text('Dein Essen'), findsOneWidget);
      for (final slot in MealSlotKind.values) {
        expect(find.byKey(Key('meal-slot-${slot.wire}')), findsOneWidget);
      }
      expect(find.text('Frühstück'), findsOneWidget);
    });

    uiTest('opens on the slot of the local time', (tester) async {
      final repo = FakeMealRepository();
      await _pumpFood(tester, repo, hour: 8);
      expect(repo.ensured, ['breakfast']);
      expect(find.text('Essen breakfast'), findsOneWidget);
    });

    uiTest('a deliberate selection is never overwritten by the clock', (
      tester,
    ) async {
      var now = DateTime(2026, 10, 6, 18);
      final repo = FakeMealRepository();
      final container = await _pumpFood(tester, repo, clock: () => now);
      expect(
        container.read(northstarMealControllerProvider).selected,
        MealSlotKind.dinner,
      );

      await tester.tap(find.byKey(const Key('meal-slot-lunch')));
      await tester.pump();
      await tester.pump();
      expect(
        container.read(northstarMealControllerProvider).selected,
        MealSlotKind.lunch,
      );

      // The clock moves into another window and the UI rebuilds repeatedly.
      now = DateTime(2026, 10, 6, 8);
      await tester.pump(const Duration(minutes: 5));
      await tester.pump();
      expect(
        container.read(northstarMealControllerProvider).selected,
        MealSlotKind.lunch,
      );
      expect(find.text('Essen lunch'), findsOneWidget);
    });

    uiTest('shows the share of the daily goal instead of kcal', (tester) async {
      await _pumpFood(tester, FakeMealRepository()); // 650 kcal / 2600 kcal
      expect(find.text('25 % deines Tagesbedarfs'), findsOneWidget);
      expect(find.textContaining('kcal'), findsNothing);
    });

    uiTest('the share is rounded to the nearest 5 %', (tester) async {
      await _pumpFood(tester, FakeMealRepository(), dailyTarget: 5400);
      // 650 / 5400 = 12.04 % -> 10 %
      expect(find.text('10 % deines Tagesbedarfs'), findsOneWidget);
    });

    uiTest(
      'an unknown daily target is stated, never turned into a percentage',
      (tester) async {
        await _pumpFood(tester, FakeMealRepository(), dailyTarget: null);
        expect(find.text('Tagesziel noch nicht festgelegt'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);
        expect(find.textContaining('kcal'), findsNothing);
      },
    );

    uiTest('a zero daily target is treated as unknown (no division by zero)', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository(), dailyTarget: 0);
      expect(find.text('Tagesziel noch nicht festgelegt'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    uiTest('unknown meal kcal is stated, never invented', (tester) async {
      final repo =
          FakeMealRepository()
            ..onEnsure =
                (slot) => slotJson(
                  slot,
                  meal: {...mealJson(slot: slot), 'total_kcal': null},
                );
      await _pumpFood(tester, repo);
      expect(find.text('Kalorien unbekannt'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    uiTest(
      'without calendar data the time is an honest slot window - never exact, never "Kalender"',
      (tester) async {
        await _pumpFood(tester, FakeMealRepository());
        expect(find.text('Üblich: 17:30–21:00 Uhr'), findsOneWidget);
        expect(find.textContaining('Kalender'), findsNothing);
        expect(find.textContaining('noch nicht ermittelt'), findsNothing);
      },
    );

    uiTest(
      'with real calendar data the time comes from a genuinely free window',
      (tester) async {
        await _pumpFood(tester, FakeMealRepository(), calendar: const []);
        expect(
          find.text('Empfohlene Zeit: 19:00 Uhr (nach deinem Kalender)'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        final busy = RawAvailabilityEventFact(
          start: DateTime(2026, 10, 6, 19).toUtc(),
          end: DateTime(2026, 10, 6, 20).toUtc(),
          isAllDay: false,
          availability: RawEventAvailability.busy,
          status: RawEventStatus.confirmed,
        );
        await _pumpFood(tester, FakeMealRepository(), calendar: [busy]);
        expect(
          find.text('Empfohlene Zeit: 18:00 Uhr (nach deinem Kalender)'),
          findsOneWidget,
          reason: 'the occupied 19:00-20:00 block is never offered',
        );
      },
    );

    uiTest('a fully booked evening says so instead of inventing a time', (
      tester,
    ) async {
      final allEvening = RawAvailabilityEventFact(
        start: DateTime(2026, 10, 6, 17).toUtc(),
        end: DateTime(2026, 10, 6, 22).toUtc(),
        isAllDay: false,
        availability: RawEventAvailability.busy,
        status: RawEventStatus.confirmed,
      );
      await _pumpFood(tester, FakeMealRepository(), calendar: [allEvening]);
      expect(
        find.text('Kein freier Zeitraum in deinem Kalender'),
        findsOneWidget,
      );
    });

    uiTest('loading shows a stable skeleton, not a card-filling spinner', (
      tester,
    ) async {
      await _pumpFood(tester, _PendingMealRepository());
      expect(find.byKey(const Key('world-card-skeleton')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.byKey(const Key('meal-slot-dinner')),
        findsOneWidget,
        reason: 'card geometry (slot controls) is already in place',
      );
    });

    uiTest('an empty slot explains what is missing and fabricates nothing', (
      tester,
    ) async {
      final repo =
          FakeMealRepository()
            ..onEnsure = (slot) => slotJson(slot, reason: 'no_eligible_recipe');
      await _pumpFood(tester, repo, hour: 8);
      expect(find.byKey(const Key('meal-unavailable')), findsOneWidget);
      expect(find.textContaining('kein passendes Rezept'), findsOneWidget);
      expect(find.byKey(const Key('meal-name')), findsNothing);
    });
  });

  group('icon-only actions', () {
    uiTest('exactly three icon-only accessible buttons in one horizontal row', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      final row = find.byKey(const Key('meal-actions'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(IconButton)),
        findsNWidgets(3),
      );
      expect(
        find.descendant(of: row, matching: find.byType(Text)),
        findsNothing,
        reason: 'no visible text labels',
      );

      for (final tip in ['Ändern', 'Neu vorschlagen', 'Erledigt']) {
        expect(find.byTooltip(tip), findsOneWidget, reason: tip);
      }
      final ys = [
        for (final key in [
          'meal-edit-button',
          'meal-refresh-button',
          'meal-done-button',
        ])
          tester.getCenter(find.byKey(Key(key))).dy,
      ];
      expect(ys.toSet(), hasLength(1), reason: 'never stacked vertically');
    });

    uiTest('Edit is a pencil, Refresh a refresh icon, Done a check', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      Icon iconOf(String key) => tester.widget<Icon>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(Icon)),
      );
      expect(iconOf('meal-edit-button').icon, Icons.edit_rounded);
      expect(iconOf('meal-refresh-button').icon, Icons.autorenew_rounded);
      expect(iconOf('meal-done-button').icon, Icons.check_rounded);
      expect(find.byIcon(Icons.tune_rounded), findsNothing);
    });

    uiTest('they carry accessible names (tooltip semantics)', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpFood(tester, FakeMealRepository());
      for (final entry
          in {
            'meal-edit-button': 'Ändern',
            'meal-refresh-button': 'Neu vorschlagen',
            'meal-done-button': 'Erledigt',
          }.entries) {
        final node = tester.getSemantics(find.byKey(Key(entry.key)));
        expect(
          node.label == entry.value || node.tooltip == entry.value,
          isTrue,
          reason:
              '${entry.key}: label="${node.label}" tooltip="${node.tooltip}"',
        );
      }
      handle.dispose();
    });

    uiTest('large text scaling on a small iPhone keeps one stable icon row', (
      tester,
    ) async {
      await _pumpFood(
        tester,
        FakeMealRepository(),
        size: const Size(320, 568),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const Key('meal-done-button')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const Key('meal-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      final rects = [
        for (final key in [
          'meal-edit-button',
          'meal-refresh-button',
          'meal-done-button',
        ])
          tester.getRect(find.byKey(Key(key))),
      ];
      expect({for (final r in rects) r.center.dy}, hasLength(1));
      expect(rects.last.right, lessThanOrEqualTo(320));
      expect(rects.first.left, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('compact <-> fullscreen', () {
    uiTest('the compact card expands to fullscreen and collapses back', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      expect(find.byKey(const Key('meal-fullscreen-button')), findsOneWidget);
      expect(find.byTooltip('Vollbild'), findsOneWidget);

      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();
      expect(find.byType(MealFullscreenScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('meal-collapse-button')));
      await tester.pumpAndSettle();
      expect(find.byType(MealFullscreenScreen), findsNothing);
      expect(find.byKey(const Key('meal-fullscreen-button')), findsOneWidget);
    });

    uiTest('fullscreen has no AppBar, no "Mahlzeit" title and no back arrow', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Mahlzeit'), findsNothing);
      expect(find.byType(BackButton), findsNothing);
      expect(find.byTooltip('Verkleinern'), findsOneWidget);
      expect(find.byIcon(Icons.close_fullscreen_rounded), findsOneWidget);
    });

    uiTest('the collapse control sits where the expand control was', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      final expand = tester.getRect(
        find.byKey(const Key('meal-fullscreen-button')),
      );
      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();
      final collapse = tester.getRect(
        find.byKey(const Key('meal-collapse-button')),
      );
      expect((collapse.right - expand.right).abs(), lessThanOrEqualTo(16));
      expect((collapse.top - expand.top).abs(), lessThanOrEqualTo(16));
    });

    uiTest('both forms share one controller state and one data fetch', (
      tester,
    ) async {
      final repo = FakeMealRepository();
      final container = await _pumpFood(tester, repo);
      await tester.tap(find.byKey(const Key('meal-slot-lunch')));
      await tester.pump();
      await tester.pump();
      final fetches = (repo.dayFetches, repo.ensured.length);

      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();
      // Fullscreen shows the lunch the user picked in the compact card.
      expect(find.text('Essen lunch'), findsWidgets);
      expect(
        container.read(northstarMealControllerProvider).selected,
        MealSlotKind.lunch,
      );
      expect((repo.dayFetches, repo.ensured.length), fetches);

      // Fullscreen has the same icon-only actions.
      expect(find.byKey(const Key('meal-actions')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('meal-actions')),
          matching: find.byType(Text),
        ),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('meal-collapse-button')));
      await tester.pumpAndSettle();
      expect(
        container.read(northstarMealControllerProvider).selected,
        MealSlotKind.lunch,
        reason: 'collapsing resets nothing',
      );
      expect((repo.dayFetches, repo.ensured.length), fetches);
    });

    uiTest('the system back gesture safely pops the fullscreen route', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();
      expect(find.byType(MealFullscreenScreen), findsOneWidget);

      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(MealFullscreenScreen), findsNothing);
      expect(find.byKey(const Key('meal-surface-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    uiTest('fullscreen shows complete ingredients, steps and facts', (
      tester,
    ) async {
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
      await _pumpFood(tester, repo, size: const Size(390, 1600));
      expect(find.text('Zutat 4'), findsNothing);
      await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
      await tester.pumpAndSettle();
      expect(find.text('Zutat 6'), findsOneWidget);
      expect(find.text('Vier.'), findsOneWidget);
      expect(find.text('25 % deines Tagesbedarfs'), findsOneWidget);
      expect(find.text('Kochdauer: 30 Min'), findsOneWidget);
    });
  });
}

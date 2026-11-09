import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/scheduling/meal_time_recommender.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/food_world_card.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_date_strip.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'support/northstar_meal_fixtures.dart';

/// Build 3 - the five-day date selector: Riverpod owns the selected date, the
/// server owns what "today" is, a future day is loaded on demand and cached,
/// and the horizon is planned with ONE bounded call.

ProviderContainer _container(
  FakeMealRepository repo, {
  DateTime Function()? clock,
}) {
  final container = ProviderContainer(
    overrides: [
      northstarMealRepositoryProvider.overrideWithValue(repo),
      todayRepositoryProvider.overrideWithValue(FakeDoneTodayRepository()),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      dailyCalorieTargetProvider.overrideWithValue(2600),
      mealCalendarEventsProvider.overrideWith((ref, day) async => null),
      mealSurfaceClockProvider.overrideWithValue(
        clock ?? () => DateTime(2026, 10, 6, 18),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

FakeMealRepository _datedRepo() =>
    FakeMealRepository()
      ..onEnsureOf =
          (date, slot) => slotJson(
            slot,
            meal: mealJson(
              slot: slot,
              planId: 'plan-$date-$slot',
              name: 'Essen $date',
              date: date,
              isFuture: date.compareTo('2026-10-06') > 0,
            ),
          );

void main() {
  group('calendar arithmetic (pure)', () {
    test('today plus exactly five days, across month and year ends', () {
      expect(mealHorizonDates('2026-10-06'), [
        '2026-10-06',
        '2026-10-07',
        '2026-10-08',
        '2026-10-09',
        '2026-10-10',
        '2026-10-11',
      ]);
      expect(mealHorizonDates('2026-12-29').last, '2027-01-03');
      expect(mealHorizonDates('2028-02-27'), contains('2028-02-29'));
      expect(mealFuturePlanDays, 5);
    });

    test('no day is skipped or doubled across a DST change', () {
      // Europe leaves summer time on 2026-10-25 (a 25-hour local day) and
      // enters it on 2026-03-29 (a 23-hour local day).
      for (final start in ['2026-10-23', '2026-03-27']) {
        final dates = mealHorizonDates(start);
        expect(dates.toSet(), hasLength(6), reason: start);
        for (var i = 1; i < dates.length; i++) {
          final previous = parseMealDate(dates[i - 1])!;
          final current = parseMealDate(dates[i])!;
          expect(current.difference(previous).inDays, 1, reason: dates[i]);
        }
      }
    });

    test('a malformed date is never turned into an invented calendar', () {
      expect(parseMealDate('2026-13-01'), isNull);
      expect(parseMealDate('2026-02-30'), isNull);
      expect(parseMealDate('heute'), isNull);
      expect(mealHorizonDates('heute'), ['heute']);
      expect(mealShortDate('heute'), 'heute');
    });

    test('labels', () {
      expect(mealShortDate('2026-10-09'), 'Fr 9.10.');
      expect(mealWeekdayShort('2026-10-11'), 'So');
      expect(
        mealDateSemantics('2026-10-06', today: '2026-10-06'),
        'Heute, Dienstag 6.10.',
      );
      expect(
        mealDateSemantics('2026-10-07', today: '2026-10-06'),
        'Mittwoch 7.10.',
      );
    });
  });

  group('controller', () {
    test('starts on today and plans the horizon with ONE call', () async {
      final repo = _datedRepo()..horizonToday = '2026-10-06';
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();

      final state = container.read(northstarMealControllerProvider);
      expect(state.today, '2026-10-06');
      expect(state.date, '2026-10-06');
      expect(state.isFutureDate, isFalse);
      expect(state.selectableDates, hasLength(6));
      expect(repo.horizonEnsures, 1);
      expect(repo.dayFetchDates, ['2026-10-06']);
    });

    test('selecting a future day loads THAT day and shows a preview', () async {
      final repo = _datedRepo()..horizonToday = '2026-10-06';
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();
      final controller = container.read(
        northstarMealControllerProvider.notifier,
      );

      await controller.selectDate('2026-10-09');
      final state = container.read(northstarMealControllerProvider);
      expect(state.date, '2026-10-09');
      expect(state.isFutureDate, isTrue);
      expect(repo.dayFetchDates.last, '2026-10-09');
      expect(repo.ensuredDates.last, '2026-10-09');
      final meal = state.selectedSlot!.requireValue.meal!;
      expect(meal.date, '2026-10-09');
      expect(meal.isFuture, isTrue);
      // No extra horizon call per day: the horizon is one request, not six.
      expect(repo.horizonEnsures, 1);
    });

    test('a date outside today .. today + 5 is ignored', () async {
      final repo = _datedRepo();
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();
      final controller = container.read(
        northstarMealControllerProvider.notifier,
      );
      final fetches = repo.dayFetches;

      await controller.selectDate('2026-10-12'); // today + 6
      await controller.selectDate('2026-10-05'); // yesterday
      await controller.selectDate('not-a-date');
      expect(
        container.read(northstarMealControllerProvider).date,
        '2026-10-06',
      );
      expect(repo.dayFetches, fetches);
    });

    test('going back shows the loaded day at once and re-reads it', () async {
      final repo = _datedRepo();
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();
      final controller = container.read(
        northstarMealControllerProvider.notifier,
      );
      await controller.selectDate('2026-10-08');

      final back = controller.selectDate('2026-10-06');
      // Synchronously after the call: the cached day is already visible.
      final immediate = container.read(northstarMealControllerProvider);
      expect(immediate.date, '2026-10-06');
      expect(immediate.selectedSlot?.valueOrNull?.meal?.date, '2026-10-06');
      await back;
      // ... and the backend was asked again (the cache is never the truth).
      expect(repo.dayFetchDates.where((d) => d == '2026-10-06'), hasLength(2));
    });

    test(
      'a replacement on a future day is sent for that day\'s plan',
      () async {
        final repo = _datedRepo();
        final container = _container(repo);
        container.listen(northstarMealControllerProvider, (_, _) {});
        await _settle();
        final controller = container.read(
          northstarMealControllerProvider.notifier,
        );
        await controller.selectDate('2026-10-10');

        final status = await controller.refreshMeal();
        expect(status, MealRefreshStatus.refreshed);
        expect(repo.refreshes.single.planId, 'plan-2026-10-10-dinner');
        expect(
          container
              .read(northstarMealControllerProvider)
              .selectedSlot!
              .requireValue
              .meal!
              .name,
          'Neues Essen',
        );
      },
    );

    test(
      'the SERVER decides what today is (business day, not device clock)',
      () async {
        // Device: 23:30 on the 6th. Server business day: already the 7th.
        final repo = _datedRepo()..horizonToday = '2026-10-07';
        final container = _container(
          repo,
          clock: () => DateTime(2026, 10, 6, 23, 30),
        );
        container.listen(northstarMealControllerProvider, (_, _) {});
        await _settle();

        final state = container.read(northstarMealControllerProvider);
        expect(state.today, '2026-10-07');
        expect(state.date, '2026-10-07');
        expect(state.selectableDates.first, '2026-10-07');
        expect(state.selectableDates.last, '2026-10-12');
        expect(repo.dayFetchDates, ['2026-10-06', '2026-10-07']);
        expect(state.isFutureDate, isFalse);
      },
    );

    test('a user who already moved to a still-valid day keeps it', () async {
      final repo = _datedRepo();
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();
      final controller = container.read(
        northstarMealControllerProvider.notifier,
      );
      await controller.selectDate('2026-10-09');

      // The app comes back to the foreground on the next business day.
      repo.horizonToday = '2026-10-07';
      await controller.syncHorizon();
      final state = container.read(northstarMealControllerProvider);
      expect(state.today, '2026-10-07');
      expect(state.date, '2026-10-09', reason: 'still inside the horizon');
    });

    test('an unreachable horizon never blocks or fakes anything', () async {
      final repo = _datedRepo(); // horizonToday == null -> the call fails
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();

      final state = container.read(northstarMealControllerProvider);
      expect(repo.horizonEnsures, 1);
      expect(state.today, '2026-10-06');
      expect(state.selectedSlot!.requireValue.meal, isNotNull);
      expect(state.actionError, isNull);
    });

    test('horizon calls are single-flight', () async {
      final repo = _datedRepo()..horizonToday = '2026-10-06';
      final container = _container(repo);
      container.listen(northstarMealControllerProvider, (_, _) {});
      await _settle();
      final controller = container.read(
        northstarMealControllerProvider.notifier,
      );
      await Future.wait([
        controller.syncHorizon(),
        controller.syncHorizon(),
        controller.syncHorizon(),
      ]);
      expect(repo.horizonEnsures, 2, reason: 'bootstrap + ONE more');
    });
  });

  group('MealDateStrip', () {
    Future<ProviderContainer> pump(
      WidgetTester tester,
      FakeMealRepository repo, {
      Size size = const Size(390, 844),
      double textScale = 1,
      SavvyTab initialTab = SavvyTab.dashboard,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = _container(repo);
      if (initialTab != SavvyTab.dashboard) {
        container.read(selectedTabProvider.notifier).select(initialTab);
      }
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
              body: SafeArea(
                child: Column(
                  children: [
                    MealDateStrip(),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: FoodWorldCard(),
                      ),
                    ),
                  ],
                ),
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

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('shows today and the next four days (five pills, B4-07)', (
      tester,
    ) async {
      await pump(tester, _datedRepo());
      final visible = mealHorizonDates('2026-10-06').take(5);
      for (final date in visible) {
        expect(find.byKey(Key('meal-date-$date')), findsOneWidget);
      }
      // The sixth planning day exists in the horizon but is not a pill, and
      // nothing scrolls horizontally any more.
      expect(find.byKey(const Key('meal-date-2026-10-11')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('meal-date-strip')),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );
      expect(mealHorizonDates('2026-10-06'), hasLength(6));
      expect(find.text('Heute'), findsOneWidget);
      expect(find.text('6.10.'), findsOneWidget);
      expect(find.text('Fr'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('tapping a day selects it and shows that day\'s preview', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final repo = _datedRepo();
      final container = await pump(tester, repo);

      await tester.tap(find.byKey(const Key('meal-date-2026-10-08')));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(
        container.read(northstarMealControllerProvider).date,
        '2026-10-08',
      );
      expect(find.text('Essen 2026-10-08'), findsOneWidget);
      expect(find.text('Vorschau · Do 8.10.'), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsNothing);
      expect(
        tester.getSemantics(find.byKey(const Key('meal-date-2026-10-08'))),
        isSemantics(
          label: 'Donnerstag 8.10.',
          isButton: true,
          isSelected: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
      await unmount(tester);
    });

    testWidgets('picking a day from another card brings Food to the front', (
      tester,
    ) async {
      final container = await pump(
        tester,
        _datedRepo(),
        initialTab: SavvyTab.finance,
      );
      await tester.tap(find.byKey(const Key('meal-date-2026-10-07')));
      await tester.pump();
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
      await unmount(tester);
    });

    for (final size in const [Size(320, 568), Size(390, 844)]) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets(
          'lays out at ${size.width.toInt()} px, text x$scale without overflow',
          (tester) async {
            await pump(tester, _datedRepo(), size: size, textScale: scale);
            expect(tester.takeException(), isNull);
            final strip = tester.getRect(
              find.byKey(const Key('meal-date-strip')),
            );
            expect(strip.height, 56, reason: 'fixed role in the layout');
            // Every pill is a full-size touch target and stays inside the strip.
            for (final date in mealHorizonDates('2026-10-06').take(5)) {
              final pill = tester.getRect(find.byKey(Key('meal-date-$date')));
              expect(pill.left, greaterThanOrEqualTo(0));
              expect(pill.right, lessThanOrEqualTo(size.width));
              expect(pill.height, greaterThanOrEqualTo(48));
              expect(pill.top, greaterThanOrEqualTo(strip.top));
              expect(pill.bottom, lessThanOrEqualTo(strip.bottom));
            }
            // The first day is visible without scrolling.
            expect(
              tester
                  .getRect(find.byKey(const Key('meal-date-2026-10-06')))
                  .left,
              greaterThanOrEqualTo(0),
            );
            await unmount(tester);
          },
        );
      }
    }
  });
}

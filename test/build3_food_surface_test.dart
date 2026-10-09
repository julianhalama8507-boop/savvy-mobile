import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/world_card_chrome.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/core/widgets/world_surface_card.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/models/northstar_meal_models.dart';
import 'package:savvy/features/meals/northstar/scheduling/meal_time_recommender.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/food_world_card.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_surface_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'support/northstar_meal_fixtures.dart';

/// Build 3 - the Food World Card: one title hierarchy, no left clipping in
/// fullscreen, and the truthful rendering of spices, packages, Meal Prep and
/// future previews. Everything shown comes from the backend payload.

Future<ProviderContainer> _pumpFood(
  WidgetTester tester,
  FakeMealRepository repo, {
  Size size = const Size(390, 844),
  double textScale = 1,
  FakeViewPadding padding = FakeViewPadding.zero,
  FakeDoneTodayRepository? today,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      northstarMealRepositoryProvider.overrideWithValue(repo),
      todayRepositoryProvider.overrideWithValue(
        today ?? FakeDoneTodayRepository(),
      ),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      dailyCalorieTargetProvider.overrideWithValue(2600),
      mealCalendarEventsProvider.overrideWith((ref, day) async => null),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 6, 18),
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
          body: SafeArea(
            child: Padding(padding: EdgeInsets.all(16), child: FoodWorldCard()),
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

FakeMealRepository _repoWith(Map<String, dynamic> meal) =>
    FakeMealRepository()
      ..onDay =
          () => dayJson([
            slotJson('breakfast'),
            slotJson('lunch'),
            slotJson('dinner', meal: meal),
          ]);

void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
  });
}

void main() {
  group('S1 - one title hierarchy', () {
    uiTest('"Dein Essen" uses the shared white headline, not a green label', (
      tester,
    ) async {
      await _pumpFood(tester, FakeMealRepository());
      final title = tester.widget<Text>(find.text('Dein Essen'));
      final context = tester.element(find.text('Dein Essen'));
      final shared = WorldCardHeader.titleStyleOf(context)!;

      expect(title.style, shared);
      expect(title.style!.color, AppColors.textPrimary);
      expect(title.style!.fontWeight, FontWeight.w800);
      expect(
        title.style!.fontSize,
        Theme.of(context).textTheme.headlineSmall!.fontSize,
      );
      // The old eyebrow style is gone.
      expect(find.text('DEIN ESSEN'), findsNothing);
    });

    testWidgets('every World Card header renders the same title style', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                for (final title in ['Dein Essen', 'Einkauf', 'Finanzen'])
                  WorldCardHeader(
                    title: title,
                    expanded: false,
                    onToggle: () {},
                  ),
              ],
            ),
          ),
        ),
      );
      final styles = {
        for (final t in ['Dein Essen', 'Einkauf', 'Finanzen'])
          tester.widget<Text>(find.text(t)).style,
      };
      expect(
        styles,
        hasLength(1),
        reason: 'one shared style, no per-card hack',
      );
      expect(styles.single!.color, AppColors.textPrimary);
    });
  });

  group('S2 - fullscreen never clips content on the left', () {
    const paddings = <String, FakeViewPadding>{
      'no insets': FakeViewPadding.zero,
      'notch + home indicator': FakeViewPadding(top: 59, bottom: 34),
      'landscape-style side insets': FakeViewPadding(
        left: 47,
        right: 47,
        top: 20,
        bottom: 21,
      ),
    };

    for (final width in const [320.0, 360.0, 375.0, 390.0, 430.0]) {
      for (final scale in const [1.0, 1.3, 2.0]) {
        for (final inset in paddings.entries) {
          uiTest('${width.toInt()} px, text x$scale, ${inset.key}', (
            tester,
          ) async {
            await _pumpFood(
              tester,
              _repoWith(
                mealJson(
                  name: 'Cremige Hähnchen-Gemüse-Pfanne mit Vollkornreis',
                  lines: [
                    lineJson(position: 0, name: 'Hähnchenbrustfilet'),
                    lineJson(position: 1, key: 'reis', name: 'Vollkornreis'),
                    lineJson(
                      position: 2,
                      key: 'pfeffer',
                      name: 'Pfeffer',
                      showQuantity: false,
                      kind: 'spice',
                    ),
                  ],
                ),
              ),
              size: Size(width, 844),
              textScale: scale,
              padding: inset.value,
            );
            await tester.tap(find.byKey(const Key('meal-fullscreen-button')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            final page = find.byType(WorldCardFullscreenPage);
            expect(page, findsOneWidget);
            final clip = tester.getRect(
              find.descendant(of: page, matching: find.byType(ClipRect)).first,
            );
            final body = tester.getRect(
              find.descendant(of: page, matching: find.byType(MealSurfaceBody)),
            );

            // The content box is EXACTLY the clip box: nothing hangs out of it
            // (the regression was a 2 px overflow, cut off on the left).
            expect(body.left, moreOrLessEquals(clip.left, epsilon: 0.01));
            expect(body.right, moreOrLessEquals(clip.right, epsilon: 0.01));
            expect(body.width, moreOrLessEquals(clip.width, epsilon: 0.01));

            // And every visible piece of text starts inside the safe viewport.
            final safeLeft = inset.value.left;
            final safeRight = width - inset.value.right;
            final texts = find.descendant(
              of: page,
              matching: find.byType(Text),
            );
            expect(texts, findsWidgets);
            for (final element in texts.evaluate()) {
              final box = element.renderObject! as RenderBox;
              final rect = box.localToGlobal(Offset.zero) & box.size;
              final label = (element.widget as Text).data;
              expect(
                rect.left,
                greaterThanOrEqualTo(clip.left - 0.01),
                reason: 'clipped on the left: "$label"',
              );
              expect(
                rect.left,
                greaterThanOrEqualTo(safeLeft),
                reason: 'outside the safe area: "$label"',
              );
              expect(
                rect.right,
                lessThanOrEqualTo(safeRight + 0.01),
                reason: 'outside the safe area: "$label"',
              );
            }
          });
        }
      }
    }

    test('the frame content box accounts for the surface border', () {
      // The fullscreen frame pre-computes its content size; the border is part
      // of that arithmetic and must stay a single shared constant.
      expect(WorldSurfaceCard.borderWidth, 1);
    });
  });

  group('ingredient presentation', () {
    uiTest('a spice is shown by name only - never with an amount', (
      tester,
    ) async {
      await _pumpFood(
        tester,
        _repoWith(
          mealJson(
            lines: [
              lineJson(position: 0, name: 'Reis', quantity: 120),
              lineJson(
                position: 1,
                key: 'pfeffer',
                name: 'Pfeffer',
                quantity: 3,
                unit: 'ml',
                kind: 'spice',
                showQuantity: false,
              ),
              // An oil keeps its amount: it is not a spice.
              lineJson(
                position: 2,
                key: 'olivenoel',
                name: 'Olivenöl',
                quantity: 10,
                unit: 'ml',
                kind: 'pantry',
                showQuantity: true,
              ),
            ],
          ),
        ),
      );
      expect(find.text('Pfeffer'), findsOneWidget);
      expect(find.byKey(const Key('meal-line-amount-1')), findsNothing);
      expect(find.textContaining('3 ml'), findsNothing);
      expect(find.text('120 g'), findsOneWidget);
      expect(find.text('10 ml'), findsOneWidget);
    });

    test('name-only is the backend flag, never a guess from the name', () {
      final named = MealLine.fromJson(
        lineJson(name: 'Pfeffer', quantity: 3, unit: 'ml'),
      );
      // No flag from the backend: the amount is shown, whatever the name says.
      expect(named.showQuantity, isTrue);
      expect(mealLineAmountText(named), '3 ml');

      final flagged = MealLine.fromJson(
        lineJson(name: 'Reis', quantity: 3, unit: 'g', showQuantity: false),
      );
      expect(mealLineAmountText(flagged), isNull);
      expect(
        () => MealLine.fromJson({...lineJson(), 'show_quantity': 'no'}),
        throwsFormatException,
      );
    });

    uiTest('a package-rounded line states the package and the demand', (
      tester,
    ) async {
      await _pumpFood(
        tester,
        _repoWith(
          mealJson(
            lines: [
              lineJson(
                position: 0,
                key: 'pasta',
                name: 'Pasta',
                quantity: 500,
                authoredQuantity: 450,
                packageCount: 1,
                packageSize: 500,
                packageUnit: 'g',
              ),
              lineJson(position: 1, key: 'sahne', name: 'Sahne', quantity: 200),
            ],
          ),
        ),
      );
      // The cooking UI uses the EXECUTABLE truth (500 g), with its reason.
      expect(find.text('500 g'), findsOneWidget);
      expect(find.text('1 × 500 g · Bedarf 450 g'), findsOneWidget);
      expect(find.textContaining('449'), findsNothing);
      // No package -> no package line (unknown stays unknown).
      expect(find.byKey(const Key('meal-line-package-1')), findsNothing);
    });

    test('package text needs the complete snapshot', () {
      MealLine line(Map<String, dynamic> extra) =>
          MealLine.fromJson({...lineJson(quantity: 1000), ...extra});
      expect(mealLinePackageText(line({})), isNull);
      expect(
        mealLinePackageText(line({'package_count': 2})),
        isNull,
        reason: 'a count without a size is not a package',
      );
      expect(
        mealLinePackageText(
          line({
            'package_count': 2,
            'package_size_amount': 500.0,
            'package_size_unit': 'g',
            'authored_quantity': 1000.0,
          }),
        ),
        '2 × 500 g',
        reason: 'an exact match repeats no demand',
      );
    });

    uiTest('uncertain nutrition is labelled, not presented as exact', (
      tester,
    ) async {
      await _pumpFood(
        tester,
        _repoWith(mealJson(nutritionPrecision: 'uncertain')),
      );
      expect(find.byKey(const Key('meal-nutrition-uncertain')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 600));

      await _pumpFood(tester, _repoWith(mealJson(nutritionPrecision: 'exact')));
      expect(find.byKey(const Key('meal-nutrition-uncertain')), findsNothing);
    });
  });

  group('Meal Prep', () {
    uiTest('the cooking meal shows how many meals and the batch totals', (
      tester,
    ) async {
      await _pumpFood(
        tester,
        _repoWith(
          mealJson(
            batchPortions: 4,
            prepRole: 'cook',
            lines: [lineJson(position: 0, name: 'Reis', quantity: 480)],
          ),
        ),
      );
      expect(find.text('Meal Prep · 4 Mahlzeiten'), findsOneWidget);
      expect(find.text('ZUTATEN FÜR 4 MAHLZEITEN'), findsOneWidget);
      // The backend's batch total is shown as is - nothing is multiplied here.
      expect(find.text('480 g'), findsOneWidget);
    });

    uiTest('a prepared portion has nothing to cook and can still be replaced', (
      tester,
    ) async {
      final repo = _repoWith({
        ...mealJson(
          planId: 'plan-portion',
          batchPortions: 4,
          prepRole: 'portion',
          prepCookDate: '2026-10-05',
          preparedFrom: 'plan-cook',
          lines: const [],
        ),
        'variant_id': null,
      });
      await _pumpFood(tester, repo);

      expect(find.byKey(const Key('meal-prepared-portion')), findsOneWidget);
      expect(find.text('Meal Prep · gekocht Mo 5.10.'), findsOneWidget);
      expect(find.text('ZUTATEN'), findsOneWidget);
      expect(
        find.text('Für dieses Essen sind keine Zutaten hinterlegt.'),
        findsNothing,
      );
      // No variant of its own: not editable - but replaceable and completable.
      IconButton button(String key) =>
          tester.widget<IconButton>(find.byKey(Key(key)));
      expect(button('meal-edit-button').onPressed, isNull);
      expect(button('meal-refresh-button').onPressed, isNotNull);
      expect(button('meal-done-button').onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('meal-refresh-button')));
      await tester.pump();
      await tester.pump();
      expect(repo.refreshes.single.planId, 'plan-portion');
      expect(repo.refreshes.single.expected, isNull);
    });

    test('an ordinary meal is neither a cook nor a portion', () {
      final meal = MealCard.fromJson(mealJson());
      expect(meal.batchPortions, 1);
      expect(meal.isBatchCook, isFalse);
      expect(meal.isPreparedPortion, isFalse);
      expect(
        () => MealCard.fromJson(mealJson(prepRole: 'reheat')),
        throwsFormatException,
      );
    });
  });

  group('Future Plan Preview', () {
    uiTest('a future meal is labelled a preview and cannot be completed', (
      tester,
    ) async {
      final today = FakeDoneTodayRepository();
      final repo = _repoWith(mealJson(date: '2026-10-09', isFuture: true));
      final container = await _pumpFood(tester, repo, today: today);

      expect(find.text('Vorschau · Fr 9.10.'), findsOneWidget);
      expect(find.byKey(const Key('meal-done-button')), findsNothing);
      // It can still be replaced and edited early.
      IconButton button(String key) =>
          tester.widget<IconButton>(find.byKey(Key(key)));
      expect(button('meal-edit-button').onPressed, isNotNull);
      expect(button('meal-refresh-button').onPressed, isNotNull);

      // Not only hidden: the controller refuses it as well.
      final done =
          await container
              .read(northstarMealControllerProvider.notifier)
              .markDone();
      expect(done, isFalse);
      expect(today.done, isEmpty);
    });

    uiTest('today keeps its Done control', (tester) async {
      await _pumpFood(tester, _repoWith(mealJson(isFuture: false)));
      expect(find.byKey(const Key('meal-done-button')), findsOneWidget);
      expect(find.byKey(const Key('meal-future-preview')), findsNothing);
    });
  });
}

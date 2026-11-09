import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/global_header.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/app/root_shell.dart';
import 'package:savvy/app/world_card_pager.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/capture/capture_zone.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/features/undo/undo_button.dart';
import 'package:savvy/features/undo/undo_controller.dart';
import 'package:savvy/features/finance/finance_world_card.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/food_world_card.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_date_strip.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/settings/settings_screen.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/shopping_world_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/widgets/budget_inventory_chart.dart';
import 'package:savvy/features/today/widgets/live_dashboard_tiles.dart';
import 'package:savvy/features/today/widgets/macro_donut_card.dart';
import 'package:savvy/features/today/widgets/next_best_action_card.dart';
import 'package:savvy/features/today/widgets/weekly_planner_entry_card.dart';

import 'support/fake_session_controller.dart';
import 'support/fake_voice.dart';
import 'support/nested_overrides.dart';
import 'support/northstar_fixtures.dart';
import 'support/northstar_meal_fixtures.dart';

/// Finance never loads (no network); it only records activation refreshes.
class _CountingFinance extends FinanceController {
  static int activations = 0;

  @override
  Future<FinanceOverview> build() => Completer<FinanceOverview>().future;

  @override
  Future<void> refreshOnActivation() async {
    activations++;
  }
}

class _FailingProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => throw Exception('offline');
}

class _RouteLog extends NavigatorObserver {
  final List<String?> pushed = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name);
  }
}

Future<ProviderContainer> _pumpShell(
  WidgetTester tester, {
  bool reduceMotion = false,
  Size size = const Size(390, 844),
  double textScale = 1,
  _RouteLog? routes,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      fakeSessionOverride,
      activeWorkspaceIdProvider.overrideWithValue('ws-shell'),
      audioRecorderBackendProvider.overrideWithValue(
        FakeAudioRecorderBackend(),
      ),
      ...nestedScreenOverrides(
        kitchen: false,
        nutrition: false,
        includeToday: true,
      ),
      northstarShoppingRepositoryProvider.overrideWithValue(
        FakeNorthstarRepository(),
      ),
      northstarMealRepositoryProvider.overrideWithValue(FakeMealRepository()),
      todayRepositoryProvider.overrideWithValue(FakeDoneTodayRepository()),
      dailyCalorieTargetProvider.overrideWithValue(2600),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 5, 9),
      ),
      rootClockProvider.overrideWithValue(() => DateTime(2026, 10, 5, 9)),
      financeControllerProvider.overrideWith(_CountingFinance.new),
      profileControllerProvider.overrideWith(_FailingProfile.new),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorObservers: [if (routes != null) routes],
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: reduceMotion,
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
        home: const RootShell(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

/// Bounded pumps: pending Finance loading never settles.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Finder get _pager => find.byKey(const Key('world-card-pager'));

double _page(WidgetTester tester) =>
    tester.widget<PageView>(_pager).controller!.page!;

Future<void> _swipeNext(WidgetTester tester) async {
  await tester.fling(_pager, const Offset(-350, 0), 1500);
  await _settle(tester);
}

Future<void> _swipePrevious(WidgetTester tester) async {
  await tester.fling(_pager, const Offset(350, 0), 1500);
  await _settle(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => _CountingFinance.activations = 0);

  group('structure', () {
    testWidgets(
      'one Scaffold, one header, one card pager, NO bottom navigation',
      (tester) async {
        await _pumpShell(tester);

        expect(find.byType(Scaffold), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).bottomNavigationBar,
          isNull,
        );
        expect(find.byType(BottomNavigationBar), findsNothing);
        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byType(GlobalHeader), findsOneWidget);
        expect(find.byType(WorldCardPager), findsOneWidget);
        expect(find.byType(AppBar), findsNothing);
        // The old bottom-navigation destinations do not exist. ("Heute" is
        // no longer in this list: Build 3's date selector legitimately labels
        // today's pill "Heute" - the navigation bar assertions above are what
        // prove there is no bottom navigation.)
        for (final label in ['Ernährung', 'Küche']) {
          expect(find.text(label), findsNothing, reason: label);
        }
        expect(find.byType(MealDateStrip), findsOneWidget);
        await _unmount(tester);
      },
    );

    testWidgets(
      'the pager holds exactly Food, Shopping and Finance card bodies',
      (tester) async {
        await _pumpShell(tester);

        final pageView = tester.widget<PageView>(_pager);
        final delegate = pageView.childrenDelegate as SliverChildListDelegate;
        expect(delegate.children, hasLength(3));
        // Card bodies, not root screens.
        expect(find.byType(FoodWorldCard), findsOneWidget);
        await _swipeNext(tester);
        expect(find.byType(ShoppingWorldCard), findsOneWidget);
        await _swipeNext(tester);
        expect(find.byType(FinanceWorldCard), findsOneWidget);
        expect(
          find.byType(Scaffold),
          findsOneWidget,
          reason: 'cards never bring their own root Scaffold',
        );
        await _unmount(tester);
      },
    );

    testWidgets(
      'the capture zone replaces the old command pill and is present on every card',
      (tester) async {
        final container = await _pumpShell(tester);
        expect(find.byType(CaptureZone), findsOneWidget);
        expect(find.byKey(const Key('capture-mic')), findsOneWidget);
        expect(
          find.byKey(const Key('universal-command-launcher')),
          findsNothing,
        );
        expect(find.textContaining('Sprich oder tippe'), findsNothing);

        for (final tab in [
          SavvyTab.shopping,
          SavvyTab.finance,
          SavvyTab.dashboard,
        ]) {
          container.read(selectedTabProvider.notifier).select(tab);
          await _settle(tester);
          expect(find.byType(CaptureZone), findsOneWidget, reason: '$tab');
        }
        await _unmount(tester);
      },
    );

    testWidgets(
      'reserved slots never overlap: header, Undo band, card, capture zone',
      (tester) async {
        await _pumpShell(tester);
        final header = tester.getRect(find.byType(GlobalHeader));
        final card = tester.getRect(find.byType(FoodWorldCard));
        final zone = tester.getRect(find.byType(CaptureZone));
        final undo = tester.getRect(find.byType(UndoSlot));

        expect(header.bottom, lessThanOrEqualTo(undo.top + 0.5));
        expect(undo.bottom, lessThanOrEqualTo(card.top + 0.5));
        expect(card.bottom, lessThanOrEqualTo(zone.top + 0.5));
        expect(
          tester
              .getRect(find.byKey(const Key('global-settings-button')))
              .overlaps(card),
          isFalse,
          reason: 'the gear never covers the card',
        );
        await _unmount(tester);
      },
    );
  });

  group('global header', () {
    testWidgets('POLAWARE is plain white, not gradient', (tester) async {
      await _pumpShell(tester);
      final title = find.byKey(const Key('global-header-title'));
      expect(tester.widget<Text>(title).data, 'POLAWARE');
      expect(tester.widget<Text>(title).style?.color, Colors.white);
      expect(
        find.ancestor(of: title, matching: find.byType(ShaderMask)),
        findsNothing,
      );
      await _unmount(tester);
    });

    testWidgets('date is the German one-line format', (tester) async {
      await _pumpShell(tester);
      final date = find.byKey(const Key('global-header-date'));
      expect(tester.widget<Text>(date).data, 'Montag 5.10.2026');
      expect(tester.widget<Text>(date).maxLines, 1);
      expect(
        tester.getSize(date).height,
        lessThan(26),
        reason: 'one text line, not weekday/date on two rows',
      );
      await _unmount(tester);
    });

    test('formatHeaderDate formats every weekday in German', () {
      expect(formatHeaderDate(DateTime(2026, 10, 5)), 'Montag 5.10.2026');
      expect(formatHeaderDate(DateTime(2026, 10, 11)), 'Sonntag 11.10.2026');
      expect(formatHeaderDate(DateTime(2026, 1, 1)), 'Donnerstag 1.1.2026');
    });

    testWidgets('the Settings gear stays visible on every World Card and opens '
        'SettingsScreen', (tester) async {
      final routes = _RouteLog();
      final container = await _pumpShell(tester, routes: routes);
      final gear = find.byKey(const Key('global-settings-button'));
      expect(find.byTooltip('Einstellungen'), findsOneWidget);

      for (final tab in [SavvyTab.shopping, SavvyTab.finance]) {
        container.read(selectedTabProvider.notifier).select(tab);
        await _settle(tester);
        expect(gear, findsOneWidget, reason: '$tab');
      }

      await tester.tap(gear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(routes.pushed, contains('settings'));
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('the Inventory shortcut sits top-left on every World Card and '
        'opens the Kitchen route; Settings stays top-right', (tester) async {
      final routes = _RouteLog();
      final container = await _pumpShell(tester, routes: routes);
      final fridge = find.byKey(const Key('global-inventory-button'));
      final gear = find.byKey(const Key('global-settings-button'));
      expect(find.byTooltip('Vorrat'), findsOneWidget);

      for (final tab in [SavvyTab.shopping, SavvyTab.finance]) {
        container.read(selectedTabProvider.notifier).select(tab);
        await _settle(tester);
        expect(fridge, findsOneWidget, reason: '$tab');
      }
      final fridgeRect = tester.getRect(fridge);
      final gearRect = tester.getRect(gear);
      expect(fridgeRect.center.dx, lessThan(gearRect.center.dx));
      expect(fridgeRect.width, greaterThanOrEqualTo(48));
      expect(fridgeRect.height, greaterThanOrEqualTo(48));
      expect(
        fridgeRect.overlaps(gearRect),
        isFalse,
        reason: 'the two header controls never overlap',
      );

      await tester.tap(fridge);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(routes.pushed, contains('nested/kitchen'));
      await _unmount(tester);
    });

    testWidgets('the removed beta chips are gone from the root experience', (
      tester,
    ) async {
      await _pumpShell(tester);
      expect(find.text('Kein Kochen'), findsNothing);
      expect(find.text('Unterwegs'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('large text and a small iPhone keep the header on one line', (
      tester,
    ) async {
      await _pumpShell(tester, size: const Size(320, 568), textScale: 2);
      expect(tester.takeException(), isNull);
      final date = find.byKey(const Key('global-header-date'));
      expect(tester.getSize(date).height, lessThan(40));
      expect(
        tester.getRect(find.byKey(const Key('global-settings-button'))).right,
        lessThanOrEqualTo(320),
      );
      await _unmount(tester);
    });
  });

  group('world card pager', () {
    testWidgets('Food is the initial World Card', (tester) async {
      final container = await _pumpShell(tester);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
      expect(_page(tester), 0);
      expect(find.byType(FoodWorldCard), findsOneWidget);
      expect(find.text('Dein Essen'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('horizontal swipes reach Shopping and Finance and come back', (
      tester,
    ) async {
      final container = await _pumpShell(tester);

      await _swipeNext(tester);
      expect(_page(tester), 1);
      expect(container.read(selectedTabProvider), SavvyTab.shopping);

      await _swipeNext(tester);
      expect(_page(tester), 2);
      expect(container.read(selectedTabProvider), SavvyTab.finance);

      await _swipePrevious(tester);
      expect(_page(tester), 1);
      expect(container.read(selectedTabProvider), SavvyTab.shopping);

      await _swipePrevious(tester);
      expect(_page(tester), 0);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
      await _unmount(tester);
    });

    testWidgets('the header does not move while the card swipes', (
      tester,
    ) async {
      await _pumpShell(tester);
      final before = tester.getRect(find.byType(GlobalHeader));
      await _swipeNext(tester);
      expect(tester.getRect(find.byType(GlobalHeader)), before);
      await _unmount(tester);
    });

    testWidgets('programmatic selectedTabProvider selection moves the card', (
      tester,
    ) async {
      final container = await _pumpShell(tester);

      container.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
      await _settle(tester);
      expect(_page(tester), 1);
      expect(find.byType(ShoppingWorldCard), findsOneWidget);

      container.read(selectedTabProvider.notifier).selectForTileKey('budget');
      await _settle(tester);
      expect(_page(tester), 2);
      await _unmount(tester);
    });

    testWidgets('a settled card has an identity transform; mid-swipe it does '
        'not (3D)', (tester) async {
      await _pumpShell(tester);
      Matrix4 transform(int i) =>
          tester
              .widget<Transform>(
                find.byKey(ValueKey('world-card-transform-$i')),
              )
              .transform;
      expect(transform(0), Matrix4.identity());

      final controller = tester.widget<PageView>(_pager).controller!;
      controller.position.jumpTo(195);
      await tester.pump();
      expect(transform(0), isNot(Matrix4.identity()));
      expect(transform(1), isNot(Matrix4.identity()));
      await _unmount(tester);
    });

    testWidgets(
      'Reduce Motion: there is no sliding pager at all - no PageView, no transforms',
      (tester) async {
        await _pumpShell(tester, reduceMotion: true);

        expect(find.byType(PageView), findsNothing);
        expect(find.byKey(const Key('world-card-pager')), findsNothing);
        expect(
          find.byKey(const Key('world-card-reduced-pager')),
          findsOneWidget,
        );
        for (final i in [0, 1, 2]) {
          expect(
            find.byKey(ValueKey('world-card-transform-$i')),
            findsNothing,
            reason: 'no 3D / parallax / scale layer exists under Reduce Motion',
          );
        }
        // All three cards stay mounted (state preserved), only one is visible.
        expect(find.byType(FoodWorldCard), findsOneWidget);
        expect(
          find.byType(ShoppingWorldCard, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byType(FinanceWorldCard, skipOffstage: false),
          findsOneWidget,
        );
        await _unmount(tester);
      },
    );

    testWidgets(
      'Reduce Motion: a USER horizontal gesture still changes the world, in both directions, '
      'without any spatial movement',
      (tester) async {
        final container = await _pumpShell(tester, reduceMotion: true);
        final reduced = find.byKey(const Key('world-card-reduced-pager'));
        final before = tester.getRect(find.byType(FoodWorldCard));

        // Mid-gesture the card does NOT follow the finger (nothing slides).
        final drag = await tester.startGesture(tester.getCenter(reduced));
        await drag.moveBy(const Offset(-30, 0));
        await tester.pump();
        await drag.moveBy(const Offset(-30, 0));
        await tester.pump();
        expect(
          tester.getRect(find.byType(FoodWorldCard)),
          before,
          reason: 'the card does not slide while the finger is down',
        );
        await drag.moveBy(const Offset(-90, 0));
        await drag.up();
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.shopping);
        expect(find.byType(ShoppingWorldCard), findsOneWidget);
        expect(
          tester.getRect(find.byType(ShoppingWorldCard)).left,
          before.left,
          reason:
              'the new card sits exactly where the old one was (a swap, not a slide)',
        );

        await tester.fling(reduced, const Offset(-300, 0), 1500);
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.finance);

        // Cannot overshoot the last world; a vertical drag selects nothing.
        await tester.fling(reduced, const Offset(-300, 0), 1500);
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.finance);

        await tester.fling(reduced, const Offset(300, 0), 1500);
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.shopping);
        await tester.fling(reduced, const Offset(300, 0), 1500);
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.dashboard);

        await tester.drag(reduced, const Offset(0, -200));
        await _settle(tester);
        expect(container.read(selectedTabProvider), SavvyTab.dashboard);
        await _unmount(tester);
      },
    );

    testWidgets('Reduce Motion: a short, slow wiggle is not a swipe', (
      tester,
    ) async {
      final container = await _pumpShell(tester, reduceMotion: true);
      final reduced = find.byKey(const Key('world-card-reduced-pager'));

      await tester.drag(reduced, const Offset(-20, 0));
      await _settle(tester);

      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
      await _unmount(tester);
    });

    testWidgets(
      'Reduce Motion: programmatic selection follows the same crossfade semantics',
      (tester) async {
        final container = await _pumpShell(tester, reduceMotion: true);
        double opacityOf(Type type) =>
            tester
                .widget<AnimatedOpacity>(
                  find
                      .ancestor(
                        of: find.byType(type, skipOffstage: false),
                        matching: find.byType(AnimatedOpacity),
                      )
                      .first,
                )
                .opacity;

        expect(opacityOf(FoodWorldCard), 1);
        expect(opacityOf(ShoppingWorldCard), 0);

        container.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
        await tester.pump();

        expect(opacityOf(FoodWorldCard), 0);
        expect(opacityOf(ShoppingWorldCard), 1);
        // The crossfade is short and never spatial: the card stays put.
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          tester.getRect(find.byType(ShoppingWorldCard)).left,
          WorldCardPager.cardMargin.left,
        );

        container.read(selectedTabProvider.notifier).selectForTileKey('budget');
        await _settle(tester);
        expect(opacityOf(FinanceWorldCard), 1);
        await _unmount(tester);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Reduce Motion: only the visible world is reachable by touch and by screen reader',
      (tester) async {
        await _pumpShell(tester, reduceMotion: true);
        final foodPointerGuard = find.ancestor(
          of: find.byType(FoodWorldCard),
          matching: find.byType(IgnorePointer),
        );
        final shoppingPointerGuard = find.ancestor(
          of: find.byType(ShoppingWorldCard, skipOffstage: false),
          matching: find.byType(IgnorePointer),
        );
        expect(
          tester.widget<IgnorePointer>(foodPointerGuard.first).ignoring,
          isFalse,
        );
        expect(
          tester.widget<IgnorePointer>(shoppingPointerGuard.first).ignoring,
          isTrue,
        );
        await _unmount(tester);
      },
    );

    testWidgets(
      'normal motion is unchanged: the pager still slides physically',
      (tester) async {
        final container = await _pumpShell(tester);
        final before = tester.getRect(find.byType(FoodWorldCard)).left;
        final controller = tester.widget<PageView>(_pager).controller!;
        controller.position.jumpTo(100);
        await tester.pump();
        expect(
          tester.getRect(find.byType(FoodWorldCard)).left,
          lessThan(before),
        );
        controller.position.jumpTo(0);
        await tester.pump();
        expect(container.read(selectedTabProvider), SavvyTab.dashboard);
        await _unmount(tester);
      },
    );

    testWidgets('the accent glow sits behind the card and follows the card', (
      tester,
    ) async {
      await _pumpShell(tester);
      final glow = find.byKey(const Key('world-card-glow'));
      expect(glow, findsOneWidget);
      // Behind: in the root Stack the glow layer comes before (is painted
      // under) the SafeArea holding header and pager.
      final rootStack = tester
          .widgetList<Stack>(find.byType(Stack))
          .firstWhere((s) => s.children.any((c) => c is SafeArea));
      final glowIndex = rootStack.children.indexWhere((c) => c is Positioned);
      final contentIndex = rootStack.children.indexWhere((c) => c is SafeArea);
      expect(glowIndex, lessThan(contentIndex));
      expect(
        WorldCardGlow.peakAlpha,
        greaterThan(0.24),
        reason: 'stronger than Build 1',
      );
      await _unmount(tester);
    });

    testWidgets('Finance activation refresh fires when Finance is re-entered', (
      tester,
    ) async {
      final container = await _pumpShell(tester);

      // Finance is built eagerly by the pager's keep-alive page list only once
      // visited; its first load is its own, so no activation refresh yet.
      container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
      await _settle(tester);
      final first = _CountingFinance.activations;

      container.read(selectedTabProvider.notifier).select(SavvyTab.dashboard);
      await _settle(tester);
      container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
      await _settle(tester);
      expect(_CountingFinance.activations, first + 1);
      await _unmount(tester);
    });
  });

  group('food card is only the meal experience', () {
    testWidgets('the old dashboard cards are absent from the root', (
      tester,
    ) async {
      await _pumpShell(tester);
      for (final type in [
        NextBestActionCard,
        MacroDonutCard,
        WeeklyPlannerEntryCard,
        LiveExpiryTile,
        LiveShoppingTile,
        BudgetInventoryChartCard,
      ]) {
        expect(find.byType(type), findsNothing, reason: '$type');
      }
      expect(find.textContaining('Fehlt für heute'), findsNothing);
      expect(find.byKey(const Key('meal-surface-card')), findsOneWidget);
      await _unmount(tester);
    });
  });

  group('Undo slot layout', () {
    for (final size in const [Size(320, 568), Size(390, 844), Size(430, 932)]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          '${size.width.toInt()}x${size.height.toInt()} at text scale $scale: Undo X, gear, card expand and capture controls never overlap',
          (tester) async {
            final container = await _pumpShell(
              tester,
              size: size,
              textScale: scale,
            );
            container
                .read(undoControllerProvider.notifier)
                .register(label: 'Hafermilch', revert: () async {});
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));

            final undo = tester.getRect(find.byKey(const Key('undo-button')));
            final gear = tester.getRect(
              find.byKey(const Key('global-settings-button')),
            );
            final expand = tester.getRect(
              find.byKey(const Key('meal-fullscreen-button')),
            );
            final controls = [
              for (final key in [
                'capture-product-button',
                'capture-mic',
                'capture-receipt-button',
              ])
                tester.getRect(find.byKey(Key(key))),
            ];

            expect(tester.takeException(), isNull);
            expect(
              undo.overlaps(gear),
              isFalse,
              reason: 'the X sits BELOW the gear',
            );
            expect(undo.top, greaterThanOrEqualTo(gear.bottom - 0.5));
            expect(
              undo.overlaps(expand),
              isFalse,
              reason: 'and never covers the card expand control',
            );
            for (final c in controls) {
              expect(undo.overlaps(c), isFalse);
              expect(expand.overlaps(c), isFalse);
              expect(gear.overlaps(c), isFalse);
            }
            expect(undo.right, lessThanOrEqualTo(size.width));
            container.read(undoControllerProvider.notifier).clear();
            await _unmount(tester);
          },
        );
      }
    }

    testWidgets('the X never appears without a reversible mutation', (
      tester,
    ) async {
      await _pumpShell(tester);
      expect(find.byKey(const Key('undo-button')), findsNothing);
      await _unmount(tester);
    });
  });

  group('layout', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('320x568 at text scale $scale: every World Card lays out', (
        tester,
      ) async {
        final container = await _pumpShell(
          tester,
          size: const Size(320, 568),
          textScale: scale,
        );
        for (final tab in SavvyTab.values) {
          container.read(selectedTabProvider.notifier).select(tab);
          await _settle(tester);
          expect(tester.takeException(), isNull, reason: '$tab @ $scale');
        }
        await _unmount(tester);
      });
    }
  });
}

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/world_card_chrome.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/widgets/world_surface_card.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/finance_screen.dart';
import 'package:savvy/features/finance/finance_world_card.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/scheduling/meal_time_recommender.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/meals/northstar/widgets/food_world_card.dart';
import 'package:savvy/features/meals/northstar/widgets/meal_surface_card.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/shopping/shopping_world_card.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'support/fake_availability_controller.dart';
import 'support/northstar_fixtures.dart';
import 'support/northstar_meal_fixtures.dart';

/// Fullscreen must read as the SAME card growing, not as an unrelated screen
/// being pushed: same surface and accent, growing from the compact card's own
/// rectangle, the collapse icon where the expand icon was, no AppBar, system
/// back safe, and no second data source / re-fetch.

class _FinanceRepo implements FinanceRepository {
  int statusFetches = 0;
  int ledgerFetches = 0;

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async {
    statusFetches++;
    return FinanceStatus.fromJson(const {
      'budget': 400.0,
      'spent': 40.0,
      'remaining': 360.0,
      'daily_allowance': 10.0,
    });
  }

  @override
  Future<Efficiency> fetchEfficiency(String workspaceId) async =>
      const Efficiency(
        consumedEur: 0,
        wastedEur: 0,
        efficiencyPct: 1,
        wasteTrackingAvailable: false,
        spendingLast7Days: [],
      );

  @override
  Future<LedgerStatus> fetchLedger(String workspaceId) async {
    ledgerFetches++;
    return const LedgerStatus(currentMemberId: 'me', entries: []);
  }

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _World {
  const _World(
    this.name,
    this.card,
    this.toggle,
    this.collapse,
    this.fullscreen,
  );
  final String name;
  final Type card;
  final String toggle;
  final String collapse;
  final Type fullscreen;
}

const _worlds = [
  _World(
    'food',
    FoodWorldCard,
    'meal-fullscreen-button',
    'meal-collapse-button',
    MealFullscreenScreen,
  ),
  _World(
    'shopping',
    ShoppingWorldCard,
    'shopping-fullscreen-button',
    'shopping-collapse-button',
    NorthstarShoppingScreen,
  ),
  _World(
    'finance',
    FinanceWorldCard,
    'finance-fullscreen-button',
    'finance-collapse-button',
    FinanceScreen,
  ),
];

Widget _cardFor(_World world) => switch (world.name) {
  'food' => const FoodWorldCard(),
  'shopping' => const ShoppingWorldCard(),
  _ => const FinanceWorldCard(),
};

class _Rig {
  _Rig(this.container, this.meals, this.shopping, this.finance);
  final ProviderContainer container;
  final FakeMealRepository meals;
  final FakeNorthstarRepository shopping;
  final _FinanceRepo finance;
}

Future<_Rig> _pump(
  WidgetTester tester,
  _World world, {
  bool reduceMotion = false,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final meals = FakeMealRepository();
  final shopping =
      FakeNorthstarRepository()
        ..onFetch =
            (scope) async => projectionJson(
              scope: scope.wire,
              items: [
                projectionItemJson(
                  key: 'milch:l',
                  name: 'Milch',
                  urgency: 'today',
                ),
              ],
            );
  final finance = _FinanceRepo();
  final container = ProviderContainer(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      northstarMealRepositoryProvider.overrideWithValue(meals),
      todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
      dailyCalorieTargetProvider.overrideWithValue(2600),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 6, 18),
      ),
      mealCalendarEventsProvider.overrideWith((ref, day) async => null),
      northstarShoppingRepositoryProvider.overrideWithValue(shopping),
      financeRepositoryProvider.overrideWithValue(finance),
      availabilityControllerProvider.overrideWith(
        FakeAvailabilityController.new,
      ),
      apiClientProvider.overrideWithValue(
        ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: _cardFor(world),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
  return _Rig(container, meals, shopping, finance);
}

class _Session extends SessionController {
  @override
  Future<SessionData?> build() async => const SessionData(
    userId: 1,
    email: 'u@example.com',
    displayName: 'U',
    workspaceId: 'ws-1',
    workspaces: [
      WorkspaceSummary(
        id: 'ws-1',
        name: 'ws-1',
        mode: 'single',
        memberId: 'm',
        isOwnerRole: true,
      ),
    ],
    accessToken: 'a',
    refreshToken: 'r',
  );
}

Rect _frame(WidgetTester tester, Type page) => tester.getRect(
  find
      .descendant(of: find.byType(page), matching: find.byType(WorldCardFrame))
      .first,
);

void main() {
  for (final world in _worlds) {
    group('${world.name} fullscreen is the SAME card expanding', () {
      testWidgets(
        'it grows out of the compact card rectangle and settles on the fullscreen rectangle',
        (tester) async {
          await _pump(tester, world);
          final compact = tester.getRect(
            find
                .descendant(
                  of: find.byType(world.card),
                  matching: find.byType(WorldCardFrame),
                )
                .first,
          );

          await tester.tap(find.byKey(Key(world.toggle)));
          await tester.pump(); // route built, animation at t = 0
          await tester.pump(const Duration(milliseconds: 16));
          final start = _frame(tester, world.fullscreen);
          for (final (a, b) in [
            (start.left, compact.left),
            (start.top, compact.top),
            (start.right, compact.right),
            (start.bottom, compact.bottom),
          ]) {
            expect(
              (a - b).abs(),
              lessThan(14),
              reason: 'starts on the compact card',
            );
          }

          await tester.pump(const Duration(milliseconds: 90));
          final middle = _frame(tester, world.fullscreen);
          expect(
            middle.width,
            greaterThan(compact.width),
            reason: 'it is growing',
          );
          expect(middle.height, greaterThan(compact.height));

          await tester.pumpAndSettle();
          final end = _frame(tester, world.fullscreen);
          expect(end.left, kWorldCardFullscreenInset.left);
          expect(end.right, 390 - kWorldCardFullscreenInset.right);
          expect(end.top, kWorldCardFullscreenInset.top);
          expect(end.height, greaterThan(middle.height));
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('colour/accent identity is preserved through the expansion', (
        tester,
      ) async {
        await _pump(tester, world);
        final compactSurface = tester.widget<WorldSurfaceCard>(
          find
              .descendant(
                of: find.byType(world.card),
                matching: find.byType(WorldSurfaceCard),
              )
              .first,
        );

        await tester.tap(find.byKey(Key(world.toggle)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final fullscreenSurface = tester.widget<WorldSurfaceCard>(
          find
              .descendant(
                of: find.byType(world.fullscreen),
                matching: find.byType(WorldSurfaceCard),
              )
              .first,
        );

        expect(fullscreenSurface.accent, compactSurface.accent);
        expect(fullscreenSurface.emphasis, compactSurface.emphasis);
        expect(
          fullscreenSurface.borderRadius,
          compactSurface.borderRadius,
          reason:
              'the corner radius is one value - it transitions naturally by being constant',
        );
        await tester.pumpAndSettle();
      });

      testWidgets('the collapse icon sits where the expand icon was', (
        tester,
      ) async {
        await _pump(tester, world);
        final compactFrame = tester.getRect(
          find
              .descendant(
                of: find.byType(world.card),
                matching: find.byType(WorldCardFrame),
              )
              .first,
        );
        final expand = tester.getRect(find.byKey(Key(world.toggle)));
        final expandOffset = (
          compactFrame.right - expand.right,
          expand.top - compactFrame.top,
        );

        await tester.tap(find.byKey(Key(world.toggle)));
        await tester.pumpAndSettle();
        final frame = _frame(tester, world.fullscreen);
        final collapse = tester.getRect(find.byKey(Key(world.collapse)));
        final collapseOffset = (
          frame.right - collapse.right,
          collapse.top - frame.top,
        );

        expect(collapse.size, expand.size, reason: 'identical 48 px target');
        expect(
          (collapseOffset.$1 - expandOffset.$1).abs(),
          lessThanOrEqualTo(1),
        );
        expect(
          (collapseOffset.$2 - expandOffset.$2).abs(),
          lessThanOrEqualTo(1),
        );
      });

      testWidgets(
        'there is no generic AppBar, back arrow or "Mahlzeit" title - only the card header',
        (tester) async {
          await _pump(tester, world);
          await tester.tap(find.byKey(Key(world.toggle)));
          await tester.pump();
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 60));
            expect(
              find.byType(AppBar),
              findsNothing,
              reason: 'not even mid-transition',
            );
            expect(find.byType(BackButton), findsNothing);
          }
          await tester.pumpAndSettle();
          expect(find.byType(AppBar), findsNothing);
          expect(find.text('Mahlzeit'), findsNothing);
          expect(find.byTooltip('Verkleinern'), findsOneWidget);
        },
      );

      testWidgets(
        'opening fullscreen re-fetches nothing and creates no second data source',
        (tester) async {
          final rig = await _pump(tester, world);
          final before = (
            rig.meals.dayFetches,
            rig.meals.ensured.length,
            rig.shopping.fetchedScopes.length,
            rig.finance.statusFetches,
            rig.finance.ledgerFetches,
          );

          await tester.tap(find.byKey(Key(world.toggle)));
          await tester.pumpAndSettle();
          final during = (
            rig.meals.dayFetches,
            rig.meals.ensured.length,
            rig.shopping.fetchedScopes.length,
            rig.finance.statusFetches,
            rig.finance.ledgerFetches,
          );
          expect(
            during,
            before,
            reason: 'the fullscreen reads the same Riverpod state',
          );

          await tester.tap(find.byKey(Key(world.collapse)));
          await tester.pumpAndSettle();
          final after = (
            rig.meals.dayFetches,
            rig.meals.ensured.length,
            rig.shopping.fetchedScopes.length,
            rig.finance.statusFetches,
            rig.finance.ledgerFetches,
          );
          expect(after, before, reason: 'collapsing resets nothing either');
        },
      );

      testWidgets('system back shrinks the card back and is safe', (
        tester,
      ) async {
        await _pump(tester, world);
        await tester.tap(find.byKey(Key(world.toggle)));
        await tester.pumpAndSettle();

        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final shrinking = _frame(tester, world.fullscreen);
        await tester.pumpAndSettle();

        expect(find.byType(world.fullscreen), findsNothing);
        expect(find.byType(world.card), findsOneWidget);
        expect(
          shrinking.width,
          lessThan(390 - 2 * kWorldCardFullscreenInset.left),
          reason: 'it was already shrinking mid-way',
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'Reduce Motion: no spatial growth - the page is final-size at once, crossfaded',
        (tester) async {
          await _pump(tester, world, reduceMotion: true);
          await tester.tap(find.byKey(Key(world.toggle)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));

          final frame = _frame(tester, world.fullscreen);
          expect(frame.left, kWorldCardFullscreenInset.left);
          expect(frame.right, 390 - kWorldCardFullscreenInset.right);
          // Final size at once: later frames do not grow any further.
          await tester.pump(const Duration(milliseconds: 40));
          expect(
            _frame(tester, world.fullscreen),
            frame,
            reason: 'no spatial growth under Reduce Motion',
          );
          await tester.pumpAndSettle();
          expect(find.byType(world.fullscreen), findsOneWidget);
          await tester.tap(find.byKey(Key(world.collapse)));
          await tester.pumpAndSettle();
          expect(find.byType(world.fullscreen), findsNothing);
        },
      );

      testWidgets(
        'small iPhone, large text: the fullscreen card lays out without overflow',
        (tester) async {
          await _pump(tester, world, size: const Size(320, 568));
          await tester.tap(find.byKey(Key(world.toggle)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    });
  }
}

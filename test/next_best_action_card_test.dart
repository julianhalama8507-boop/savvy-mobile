import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/today/widgets/next_best_action_card.dart';

import 'support/nested_overrides.dart';
import 'support/route_log.dart';

/// SPEC-016A — `NextBestActionCard`: renders the Top-1 candidate, routes to
/// the right world on tap, and never offers a reroll affordance (the
/// deterministic Next Best Action has no candidate pool to reroll from).
///
/// SPEC-025A rewrites the execution-CTA coverage in this file: the explicit
/// primary button ("Öffnen" / "Als gegessen markieren") now calls
/// `TodayController.accept` (which records `accepted`, and for
/// `planned_meal` also invokes the real canonical Meal Completion command
/// server-side) instead of calling `markDone` directly — see
/// `next_best_action_card.dart`'s module docstring. `_FakeTodayController`
/// below mirrors `meal_timeline_test.dart`'s established seam (overriding
/// `todayControllerProvider` puts every lifecycle call fully under the
/// test's control without needing to also fake `syncAllDomains`'s other
/// domain controllers, already covered elsewhere).
///
/// Every `_pump` call also installs a benign default `todayRepositoryProvider`
/// override — `NextBestActionCard.initState` now unconditionally calls
/// `TodayController.recordShownOnce` (SPEC-025A's exposure guard), which
/// reaches the repository whenever the test does NOT also override
/// `todayControllerProvider` itself; without a safe default, tests that
/// only care about rendering/navigation would otherwise attempt a real
/// network call.

NextBestAction _action({
  NextBestActionType type = NextBestActionType.expiry,
  String title = 'Magerquark heute verbrauchen',
  String reason = 'Läuft morgen ab.',
  NextBestActionDestination destination = NextBestActionDestination.kitchen,
  String? planId,
  String? recipeId,
  String recommendationFingerprint = 'fp-1',
}) =>
    NextBestAction(
      type: type,
      title: title,
      reason: reason,
      reasonFacts: const NextBestActionReasonFacts(count: 1),
      action: NextBestActionActionPayload(
        destination: destination,
        itemIds: const [1],
        planId: planId,
        recipeId: recipeId,
      ),
      recommendationFingerprint: recommendationFingerprint,
    );

/// A safe, inert default for the SPEC-025A lifecycle calls
/// `recordShownOnce` fires from `initState`/`didUpdateWidget` — every
/// method here either no-ops or returns a trivial success value; nothing
/// performs real I/O. Used only when a test has NOT already overridden
/// `todayControllerProvider` with `_FakeTodayController` (which takes
/// precedence — this repository is then never reached at all). The
/// CONTROLLER's own exposure-caching/idempotency behavior (SPEC-025A's
/// actual dedup logic) is unit-tested directly against a repository fake
/// in `today_controller_exposure_test.dart`, not here — this widget test
/// file only needs lifecycle CALLS to be observable, not exposure minting
/// itself.
class _InertTodayRepository implements TodayRepository {
  @override
  Future<TodayResponse> fetchToday(String workspaceId, {Set<TodayContext> context = const {}, bool busy = false}) async =>
      throw UnimplementedError('not exercised — NextBestActionCard takes its '
          'action/dayState as constructor params, never from this provider');

  @override
  Future<MagicTapResult> markMealDone(String workspaceId, String planId) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> replaced(String workspaceId, String exposureId) =>
      throw UnimplementedError();

  @override
  Future<TodayActionEventResult> recordShown(
          String workspaceId, NextBestAction action,
          {required String idempotencyKey}) async =>
      const TodayActionEventResult(id: 1, eventType: 'shown', exposureId: 'x');

  @override
  Future<TodayActionEventResult> dismiss(
          String workspaceId, String exposureId, DismissReason reason) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'dismissed', exposureId: 'x');

  @override
  Future<TodayActionEventResult> snooze(
          String workspaceId, String exposureId, SnoozeWindow window) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'snoozed', exposureId: 'x');

  @override
  Future<TodayActionEventResult> sendFeedback(
          String workspaceId, String exposureId,
          {required bool positive}) async =>
      const TodayActionEventResult(
          id: 1, eventType: 'feedback_positive', exposureId: 'x');

  @override
  Future<TodayActionAcceptResult> accept(
          String workspaceId, String exposureId, NextBestAction action) async =>
      const TodayActionAcceptResult(accepted: true, completed: false);
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required NextBestAction? action,
  String dayState = 'IN_PROGRESS',
  List<NextBestAction> alternatives = const [],
  List<Override> overrides = const [],
  List<NavigatorObserver> observers = const [],
}) async {
  final container = ProviderContainer(overrides: [
    todayRepositoryProvider.overrideWithValue(_InertTodayRepository()),
    activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    ...nestedScreenOverrides(),
    ...overrides,
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorObservers: observers,
        home: Scaffold(
          body: NextBestActionCard(
            action: action,
            dayState: dayState,
            alternatives: alternatives,
          ),
        ),
      ),
    ),
  );
  return container;
}

/// SPEC-025A test double — every lifecycle write is captured via
/// caller-supplied callbacks, never sent anywhere real. `onAccept` defaults
/// to a navigation-only-shaped result (`completed: false`) so tests that
/// don't care about completion still pump cleanly.
///
/// IMPORTANT: `overrideWith` may invoke its factory more than once (e.g.
/// `autoDispose` recreating the provider) — this class must therefore be
/// constructed FRESH on every factory call (`() => _FakeTodayController(...)`),
/// never hoisted to a single shared instance reused across calls (Riverpod
/// rejects re-initializing the same Notifier instance a second time). Any
/// state a test wants to inspect afterward is threaded through as a plain
/// callback into a local variable in the test itself, which safely
/// accumulates across however many instances actually get created.
class _FakeTodayController extends TodayController {
  _FakeTodayController({
    this.onAccept,
    this.onShown,
    this.onDismiss,
    this.onSnooze,
    this.onFeedback,
    this.onReplace,
  });

  final Future<TodayActionAcceptResult> Function(NextBestAction action)?
      onAccept;
  final void Function(NextBestAction action)? onShown;
  final void Function(NextBestAction action, DismissReason reason)? onDismiss;
  final void Function(NextBestAction action, SnoozeWindow window)? onSnooze;
  final void Function(NextBestAction action, bool positive)? onFeedback;
  final void Function(NextBestAction current, NextBestAction alternative)?
      onReplace;

  @override
  Future<TodayResponse> build() async => TodayResponse.fromJson({
        'workspace_id': 'ws-1',
        'date': '2026-08-22',
        'day_state': 'IN_PROGRESS',
        'recommendation': {
          'plan_id': null,
          'slot': null,
          'recipe': null,
          'reason': null,
        },
        'next_best_action': null,
        'tiles': <dynamic>[],
        'macros': {
          'total': 0.0,
          'goal': 2000,
          'remaining': 2000.0,
          'pct': 0.0,
          'over': false,
          'carbs': 0.0,
          'protein': 0.0,
          'fat': 0.0,
          'carbs_goal': 200,
          'protein_goal': 150,
          'fat_goal': 67,
        },
        'plan': <dynamic>[],
      });

  @override
  Future<void> recordShownOnce(NextBestAction action) async {
    onShown?.call(action);
  }

  @override
  Future<TodayActionAcceptResult> accept(NextBestAction action) {
    if (onAccept != null) return onAccept!(action);
    return Future.value(
        const TodayActionAcceptResult(accepted: true, completed: false));
  }

  @override
  Future<void> dismiss(NextBestAction action, DismissReason reason) async {
    onDismiss?.call(action, reason);
  }

  @override
  Future<void> snooze(NextBestAction action, SnoozeWindow window) async {
    onSnooze?.call(action, window);
  }

  @override
  Future<void> sendFeedback(NextBestAction action,
      {required bool positive}) async {
    onFeedback?.call(action, positive);
  }

  @override
  Future<void> replacePrimaryWithAlternative(
    NextBestAction current,
    NextBestAction alternative,
  ) async {
    onReplace?.call(current, alternative);
  }
}

void main() {
  group('NextBestActionCard — rendering', () {
    testWidgets('renders the candidate title and reason', (tester) async {
      await _pump(tester, action: _action());
      expect(find.text('Magerquark heute verbrauchen'), findsOneWidget);
      expect(find.text('Läuft morgen ab.'), findsOneWidget);
    });

    testWidgets('never renders a reroll affordance', (tester) async {
      await _pump(tester, action: _action());
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
      expect(find.textContaining('Überspringen'), findsNothing);
    });

    testWidgets('null action + IN_PROGRESS renders the calm empty state, '
        'not the day-complete state', (tester) async {
      await _pump(tester, action: null, dayState: 'IN_PROGRESS');
      expect(find.text('Alles Wichtige ist im Blick.'), findsOneWidget);
      expect(find.text('Tag abgeschlossen! 🎉'), findsNothing);
    });

    testWidgets('null action + DAY_COMPLETE renders the day-complete state',
        (tester) async {
      await _pump(tester, action: null, dayState: 'DAY_COMPLETE');
      expect(find.text('Tag abgeschlossen! 🎉'), findsOneWidget);
      expect(find.text('Alles Wichtige ist im Blick.'), findsNothing);
    });
  });

  group('NextBestActionCard — typed navigation', () {
    testWidgets('expiry opens the nested Kitchen screen', (tester) async {
      final log = RouteLog();
      final container = await _pump(
        tester,
        observers: [log],
        action: _action(
          type: NextBestActionType.expiry,
          destination: NextBestActionDestination.kitchen,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(log.openedKitchen, isTrue);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });

    testWidgets('shopping_shortfall routes to the Shopping tab',
        (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.shoppingShortfall,
          title: 'Milch für heute einkaufen',
          reason: 'Fehlt für dein geplantes Abendessen.',
          destination: NextBestActionDestination.shopping,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.shopping);
    });

    testWidgets('nutrition_gap routes to the Nutrition tab', (tester) async {
      final log = RouteLog();
      final container = await _pump(
        tester,
        observers: [log],
        action: _action(
          type: NextBestActionType.nutritionGap,
          title: '58 g Protein offen',
          reason: 'Dein heutiges Proteinziel ist noch deutlich offen.',
          destination: NextBestActionDestination.nutrition,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(log.openedNutrition, isTrue);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });

    testWidgets(
        'the "Öffnen" button accepts then navigates the same as the tap',
        (tester) async {
      final fake = _FakeTodayController();
      final log = RouteLog();
      final container = await _pump(
        tester,
        observers: [log],
        action: _action(destination: NextBestActionDestination.kitchen),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );
      await tester.tap(find.text('Öffnen'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(log.openedKitchen, isTrue);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });

    testWidgets('recipe_suggestion opens RecipesScreen via Navigator.push '
        '(no bottom-nav tab to switch to)', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          title: 'Koche heute Omelett',
          reason: 'Alles dafür ist da und Eier laufen heute ab.',
          destination: NextBestActionDestination.recipes,
        ),
      );
      final tabBefore = container.read(selectedTabProvider);

      await tester.tap(find.byType(NextBestActionCard));
      await tester.pumpAndSettle();

      expect(find.byType(RecipesScreen), findsOneWidget);
      // Never a tab switch for this destination — there is no
      // `SavvyTab.recipes`; the screen is pushed instead.
      expect(container.read(selectedTabProvider), tabBefore);
    });

    testWidgets('planned_meal routes to the Dashboard tab', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          reason: 'Alles dafür ist bereits da.',
          destination: NextBestActionDestination.today,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });
  });

  group('NextBestActionCard — planned_meal rendering', () {
    testWidgets('renders the planned_meal title and reason', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          reason: 'Alles dafür ist da und Magerquark läuft heute ab.',
          destination: NextBestActionDestination.today,
        ),
      );
      expect(find.text('Koche heute Bolognese'), findsOneWidget);
      expect(
        find.text('Alles dafür ist da und Magerquark läuft heute ab.'),
        findsOneWidget,
      );
    });

    testWidgets('planned_meal never renders a reroll affordance either',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
        ),
      );
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
    });
  });

  group('NextBestActionCard — recipe_suggestion rendering', () {
    testWidgets('renders the recipe_suggestion title and reason', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          title: 'Koche heute Omelett',
          reason: 'Alles dafür ist da und Eier laufen heute ab.',
          destination: NextBestActionDestination.recipes,
        ),
      );
      expect(find.text('Koche heute Omelett'), findsOneWidget);
      expect(
        find.text('Alles dafür ist da und Eier laufen heute ab.'),
        findsOneWidget,
      );
    });

    testWidgets('recipe_suggestion never renders a reroll affordance either',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.recipeSuggestion,
          destination: NextBestActionDestination.recipes,
        ),
      );
      expect(find.textContaining('würfeln'), findsNothing);
      expect(find.byIcon(Icons.autorenew_rounded), findsNothing);
    });
  });

  group('NextBestActionCard — SPEC-025A shown exposure', () {
    // The actual exposure-minting/idempotency-key/dedup logic now lives
    // entirely in `TodayController` (SPEC-025A correction — see that
    // class's docstring) and is unit-tested directly against a repository
    // fake in `today_controller_exposure_test.dart`. This widget only
    // needs to prove it ASKS the controller to record shown whenever a
    // real action renders — on first build AND on every rebuild, since
    // `TodayController.recordShownOnce` is what's responsible for turning
    // a same-fingerprint rebuild into a no-op network-wise.
    testWidgets('asks the controller to record shown when a real action renders',
        (tester) async {
      var shownCount = 0;
      await _pump(
        tester,
        action: _action(),
        overrides: [
          todayControllerProvider.overrideWith(
              () => _FakeTodayController(onShown: (_) => shownCount++)),
        ],
      );
      await tester.pumpAndSettle();
      expect(shownCount, greaterThanOrEqualTo(1));
    });

    testWidgets('never asks to record shown for a null action', (tester) async {
      var shownCount = 0;
      await _pump(
        tester,
        action: null,
        overrides: [
          todayControllerProvider.overrideWith(
              () => _FakeTodayController(onShown: (_) => shownCount++)),
        ],
      );
      await tester.pumpAndSettle();
      expect(shownCount, 0);
    });
  });

  group('NextBestActionCard — SPEC-025A Warum explanation', () {
    testWidgets('shows only backend-provided facts, expandable on tap',
        (tester) async {
      await _pump(
        tester,
        action: NextBestAction(
          type: NextBestActionType.expiry,
          title: 'Magerquark heute verbrauchen',
          reason: 'Läuft morgen ab.',
          reasonFacts: const NextBestActionReasonFacts(
            itemNames: ['Magerquark'],
            nearestDaysUntilExpiry: 1,
          ),
          action: const NextBestActionActionPayload(
            destination: NextBestActionDestination.kitchen,
            itemIds: [1],
          ),
          recommendationFingerprint: 'fp-1',
        ),
      );
      expect(find.text('Warum diese Empfehlung?'), findsOneWidget);
      expect(find.textContaining('Betrifft: Magerquark'), findsNothing);

      await tester.tap(find.text('Warum diese Empfehlung?'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Betrifft: Magerquark'), findsOneWidget);
      expect(find.textContaining('Läuft in 1 Tag(en) ab'), findsOneWidget);
    });
  });

  group('NextBestActionCard — SPEC-025A dismiss', () {
    testWidgets('picking a reason calls dismiss with that closed reason',
        (tester) async {
      var dismissCount = 0;
      DismissReason? lastReason;
      await _pump(
        tester,
        action: _action(),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onDismiss: (_, reason) {
                  dismissCount++;
                  lastReason = reason;
                },
              )),
        ],
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Verwerfen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jetzt nicht'));
      await tester.pumpAndSettle();

      expect(dismissCount, 1);
      expect(lastReason, DismissReason.notNow);
    });

    testWidgets('closing the sheet without picking a reason dismisses nothing',
        (tester) async {
      var dismissCount = 0;
      await _pump(
        tester,
        action: _action(),
        overrides: [
          todayControllerProvider.overrideWith(() =>
              _FakeTodayController(onDismiss: (_, _) => dismissCount++)),
        ],
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Verwerfen'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20)); // dismiss the sheet by tapping outside
      await tester.pumpAndSettle();

      expect(dismissCount, 0);
    });
  });

  group('NextBestActionCard — SPEC-025A snooze', () {
    testWidgets('picking a window calls snooze with that semantic window',
        (tester) async {
      var snoozeCount = 0;
      SnoozeWindow? lastWindow;
      await _pump(
        tester,
        action: _action(),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onSnooze: (_, window) {
                  snoozeCount++;
                  lastWindow = window;
                },
              )),
        ],
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Später erinnern'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Morgen'));
      await tester.pumpAndSettle();

      expect(snoozeCount, 1);
      expect(lastWindow, SnoozeWindow.tomorrow);
    });
  });

  group('NextBestActionCard — SPEC-025A accept / execution CTA', () {
    testWidgets(
        'renders the explicit execution CTA, not the generic Öffnen button',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-abc',
        ),
      );
      expect(find.text('Als gegessen markieren'), findsOneWidget);
      expect(find.text('Öffnen'), findsNothing);
    });

    testWidgets('non-planned types still render the plain Öffnen CTA',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.expiry,
          destination: NextBestActionDestination.kitchen,
        ),
      );
      expect(find.text('Öffnen'), findsOneWidget);
      expect(find.text('Als gegessen markieren'), findsNothing);
    });

    testWidgets(
        'missing plan_id renders a disabled CTA and never calls accept',
        (tester) async {
      final fake = _FakeTodayController(onAccept: (_) async {
        fail('accept must never be called for a missing plan_id');
      });
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: null,
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);

      await tester.tap(find.text('Als gegessen markieren'),
          warnIfMissed: false);
      await tester.pumpAndSettle();
    });

    testWidgets('empty (non-null) plan_id also renders a disabled CTA',
        (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: '',
        ),
      );
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);
    });

    testWidgets(
        'tapping the CTA calls accept with the exact backend-provided action',
        (tester) async {
      NextBestAction? calledWith;
      final fake = _FakeTodayController(onAccept: (action) async {
        calledWith = action;
        return const TodayActionAcceptResult(
            accepted: true, completed: true, loggedKcal: 420);
      });
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-xyz-789',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(calledWith?.action.planId, 'plan-xyz-789');
    });

    testWidgets(
        'successful completion shows the success SnackBar with the returned '
        'kcal and restores the CTA', (tester) async {
      final fake = _FakeTodayController(
        onAccept: (action) async => const TodayActionAcceptResult(
            accepted: true, completed: true, loggedKcal: 512),
      );
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(find.text('Guten Appetit! 512 kcal geloggt.'), findsOneWidget);
      // The CTA is usable again — not stuck showing the busy spinner.
      expect(find.text('Als gegessen markieren'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('completion feedback thumbs-up calls sendFeedback(positive: true)',
        (tester) async {
      var feedbackCount = 0;
      bool? lastPositive;
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: (action) async => const TodayActionAcceptResult(
                    accepted: true, completed: true, loggedKcal: 300),
                onFeedback: (_, positive) {
                  feedbackCount++;
                  lastPositive = positive;
                },
              )),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.thumb_up_outlined));
      await tester.pump();

      expect(feedbackCount, 1);
      expect(lastPositive, true);
    });

    testWidgets(
        'a real ApiException failure surfaces its message, never a false '
        'success, and restores the CTA', (tester) async {
      final fake = _FakeTodayController(onAccept: (_) async {
        throw const ApiException(
            statusCode: 422, message: 'Nicht genug Zutaten.');
      });
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(find.text('Nicht genug Zutaten.'), findsOneWidget);
      expect(find.textContaining('Guten Appetit'), findsNothing);
      expect(find.text('Als gegessen markieren'), findsOneWidget);
    });

    testWidgets(
        'an unexpected (non-ApiException) failure shows the honest generic '
        'error message', (tester) async {
      final fake = _FakeTodayController(
        onAccept: (_) async => throw StateError('boom, not an ApiException'),
      );
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(find.text('Aktion fehlgeschlagen.'), findsOneWidget);
    });

    testWidgets(
        'a second tap while the first request is in flight does not trigger '
        'a second accept call (deterministic Completer control — no '
        'Future.delayed, no timers, no wall-clock timing)', (tester) async {
      var callCount = 0;
      final completer = Completer<TodayActionAcceptResult>();
      final fake = _FakeTodayController(onAccept: (_) async {
        callCount++;
        return completer.future;
      });
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      expect(find.text('Als gegessen markieren'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(callCount, 0);

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pump();

      expect(callCount, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final busyButton = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(busyButton.onPressed, isNull,
          reason: 'the execution button must be disabled while an accept '
              'request is in flight');
      expect(find.textContaining('Guten Appetit'), findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pump();

      expect(callCount, 1,
          reason: 'a tap on the disabled button while the first request '
              'is pending must never start a second accept call');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      completer.complete(const TodayActionAcceptResult(
          accepted: true, completed: true, loggedKcal: 300));
      await tester.pumpAndSettle();

      expect(find.text('Guten Appetit! 300 kcal geloggt.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Als gegessen markieren'), findsOneWidget);
      final settledButton =
          tester.widget<FilledButton>(find.byType(FilledButton));
      expect(settledButton.onPressed, isNotNull);
      expect(callCount, 1);
    });

    testWidgets(
        'tapping the card body/header does NOT trigger accept — only the '
        'explicit CTA may record intent/mutate', (tester) async {
      var callCount = 0;
      final fake = _FakeTodayController(onAccept: (_) async {
        callCount++;
        return const TodayActionAcceptResult(accepted: true, completed: true, loggedKcal: 300);
      });
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: fake.onAccept,
                onShown: fake.onShown,
                onDismiss: fake.onDismiss,
                onSnooze: fake.onSnooze,
                onFeedback: fake.onFeedback,
              )),
        ],
      );

      // Tap an unambiguous body/header point — the title text — never the
      // CTA button itself.
      await tester.tap(find.text('Koche heute Bolognese'));
      await tester.pump();

      expect(callCount, 0);
      // The pre-existing navigation-only behavior still fires normally.
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    });
  });

  group('NextBestActionCard — SPEC-025B Andere Idee', () {
    testWidgets('no affordance at all when there are no alternatives',
        (tester) async {
      await _pump(tester, action: _action(), alternatives: const []);
      expect(find.text('Andere Idee'), findsNothing);
    });

    testWidgets('tapping Andere Idee replaces with the FIRST backend-ranked '
        'alternative, unaltered — never a client reordering', (tester) async {
      NextBestAction? capturedCurrent;
      NextBestAction? capturedAlternative;
      final current = _action(recommendationFingerprint: 'fp-current');
      final alt1 = _action(
        type: NextBestActionType.shoppingShortfall,
        title: 'Für heute fehlen 2 Zutaten',
        recommendationFingerprint: 'fp-alt-1',
      );
      final alt2 = _action(
        type: NextBestActionType.nutritionGap,
        title: '20 g Protein offen',
        recommendationFingerprint: 'fp-alt-2',
      );
      await _pump(
        tester,
        action: current,
        alternatives: [alt1, alt2],
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onReplace: (c, a) {
                  capturedCurrent = c;
                  capturedAlternative = a;
                },
              )),
        ],
      );

      await tester.tap(find.text('Andere Idee'));
      await tester.pumpAndSettle();

      expect(capturedCurrent, same(current));
      expect(capturedAlternative, same(alt1)); // the FIRST one, never alt2
    });

    testWidgets('never fires accept/dismiss/markMealDone', (tester) async {
      var acceptCount = 0;
      final current = _action();
      final alt = _action(
        type: NextBestActionType.nutritionGap,
        recommendationFingerprint: 'fp-alt',
      );
      await _pump(
        tester,
        action: current,
        alternatives: [alt],
        overrides: [
          todayControllerProvider.overrideWith(() => _FakeTodayController(
                onAccept: (a) async {
                  acceptCount++;
                  return const TodayActionAcceptResult(
                      accepted: true, completed: false);
                },
              )),
        ],
      );

      await tester.tap(find.text('Andere Idee'));
      await tester.pumpAndSettle();

      expect(acceptCount, 0);
    });
  });

  group('NextBestActionCard — SPEC-025C explainability & preview', () {
    testWidgets('renders a PERSONAL line only when a real reason exists',
        (tester) async {
      await _pump(
        tester,
        action: NextBestAction(
          type: NextBestActionType.expiry,
          title: 'Magerquark heute verbrauchen',
          reason: 'Läuft morgen ab.',
          reasonFacts: const NextBestActionReasonFacts(
            itemNames: ['Magerquark'], nearestDaysUntilExpiry: 1,
          ),
          action: const NextBestActionActionPayload(
            destination: NextBestActionDestination.kitchen, itemIds: [1],
          ),
          recommendationFingerprint: 'fp-1',
          personalFitReasons: const [
            PersonalFitReason(
                code: 'recently_completed_same_target',
                evidenceCount: 2, windowDays: 14),
          ],
        ),
      );

      await tester.tap(find.text('Warum diese Empfehlung?'));
      await tester.pumpAndSettle();

      expect(find.text('• Das hast du zuletzt erledigt.'), findsOneWidget);
    });

    testWidgets('no PERSONAL line at all when personalFitReasons is empty',
        (tester) async {
      await _pump(
        tester,
        action: NextBestAction(
          type: NextBestActionType.expiry,
          title: 'Magerquark heute verbrauchen',
          reason: 'Läuft morgen ab.',
          reasonFacts: const NextBestActionReasonFacts(
            itemNames: ['Magerquark'], nearestDaysUntilExpiry: 1,
          ),
          action: const NextBestActionActionPayload(
            destination: NextBestActionDestination.kitchen, itemIds: [1],
          ),
          recommendationFingerprint: 'fp-1',
        ),
      );

      await tester.tap(find.text('Warum diese Empfehlung?'));
      await tester.pumpAndSettle();

      expect(find.textContaining('zuletzt'), findsNothing);
    });

    testWidgets('renders a truthful kcal/protein preview when present',
        (tester) async {
      await _pump(
        tester,
        action: NextBestAction(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          reason: 'Alles dafür ist bereits da.',
          reasonFacts: const NextBestActionReasonFacts(
            previewKcal: 700, previewProteinG: 40,
          ),
          action: const NextBestActionActionPayload(
            destination: NextBestActionDestination.today,
            itemIds: [], planId: 'plan-1',
          ),
          recommendationFingerprint: 'fp-1',
        ),
      );
      expect(find.text('700 kcal · 40 g Protein'), findsOneWidget);
    });

    testWidgets('renders nothing (never "0 kcal") when preview is null',
        (tester) async {
      await _pump(tester, action: _action());
      expect(find.textContaining('kcal'), findsNothing);
    });
  });
}

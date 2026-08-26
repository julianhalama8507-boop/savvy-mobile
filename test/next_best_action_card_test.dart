import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/recipes/recipes_screen.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/today/widgets/next_best_action_card.dart';

/// SPEC-016A — `NextBestActionCard`: renders the Top-1 candidate, routes to
/// the right world on tap, and never offers a reroll affordance (the
/// deterministic Next Best Action has no candidate pool to reroll from).
///
/// SPEC-020A extends this coverage: for `planned_meal` only, an explicit
/// "Als gegessen markieren" CTA executes the existing canonical
/// `TodayController.markDone` — the whole-card/header tap itself must stay
/// navigation-only for every type, including `planned_meal`. The
/// `_FakeTodayController` below mirrors `meal_timeline_test.dart`'s own
/// established seam exactly: overriding `todayControllerProvider` puts
/// `markDone` fully under the test's control without needing to also fake
/// the other domain controllers `syncAllDomains` touches (already covered
/// elsewhere, not re-verified here).

NextBestAction _action({
  NextBestActionType type = NextBestActionType.expiry,
  String title = 'Magerquark heute verbrauchen',
  String reason = 'Läuft morgen ab.',
  NextBestActionDestination destination = NextBestActionDestination.kitchen,
  String? planId,
  String? recipeId,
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
    );

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required NextBestAction? action,
  String dayState = 'IN_PROGRESS',
  List<Override> overrides = const [],
}) async {
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: NextBestActionCard(action: action, dayState: dayState),
        ),
      ),
    ),
  );
  return container;
}

/// SPEC-020A test double — mirrors `meal_timeline_test.dart`'s
/// `_FakeTodayController` exactly (same shape, same rationale), kept local
/// to this file per this repo's existing convention of a small,
/// file-scoped fake per test file rather than a shared support class.
class _FakeTodayController extends TodayController {
  _FakeTodayController({this.onMarkDone});

  final Future<MagicTapResult> Function(String planId)? onMarkDone;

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
  Future<MagicTapResult> markDone(String planId) {
    if (onMarkDone != null) return onMarkDone!(planId);
    return Future.value(MagicTapResult(
      planId: planId,
      status: 'done',
      loggedKcal: 300,
      deductions: const [],
    ));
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
    testWidgets('expiry routes to the Kitchen tab', (tester) async {
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.expiry,
          destination: NextBestActionDestination.kitchen,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.kitchen);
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
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.nutritionGap,
          title: '58 g Protein offen',
          reason: 'Dein heutiges Proteinziel ist noch deutlich offen.',
          destination: NextBestActionDestination.nutrition,
        ),
      );
      await tester.tap(find.byType(NextBestActionCard));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.nutrition);
    });

    testWidgets('the "Öffnen" button triggers the same navigation as the tap',
        (tester) async {
      final container = await _pump(
        tester,
        action: _action(destination: NextBestActionDestination.kitchen),
      );
      await tester.tap(find.text('Öffnen'));
      await tester.pump();
      expect(container.read(selectedTabProvider), SavvyTab.kitchen);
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

    testWidgets('planned_meal routes to the Today tab', (tester) async {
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
      expect(container.read(selectedTabProvider), SavvyTab.today);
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

  group('NextBestActionCard — SPEC-020A planned_meal execution CTA', () {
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
        'missing plan_id renders a disabled CTA and never sends a mutation',
        (tester) async {
      var callCount = 0;
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: null,
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(onMarkDone: (planId) async {
              callCount++;
              return MagicTapResult(
                planId: planId,
                status: 'done',
                loggedKcal: 300,
                deductions: const [],
              );
            }),
          ),
        ],
      );

      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);

      await tester.tap(find.text('Als gegessen markieren'),
          warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(callCount, 0);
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
        'tapping the CTA calls markDone with the exact backend-provided plan id',
        (tester) async {
      String? calledWith;
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-xyz-789',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(onMarkDone: (planId) async {
              calledWith = planId;
              return MagicTapResult(
                planId: planId,
                status: 'done',
                loggedKcal: 420,
                deductions: const [],
              );
            }),
          ),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(calledWith, 'plan-xyz-789');
    });

    testWidgets(
        'successful completion shows the success SnackBar with the returned '
        'kcal and restores the CTA', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(
              onMarkDone: (planId) async => MagicTapResult(
                planId: planId,
                status: 'done',
                loggedKcal: 512,
                deductions: const [],
              ),
            ),
          ),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(find.text('Guten Appetit! 512 kcal geloggt.'), findsOneWidget);
      // The CTA is usable again — not stuck showing the busy spinner.
      expect(find.text('Als gegessen markieren'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets(
        'a real ApiException failure surfaces its message, never a false '
        'success, and restores the CTA', (tester) async {
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(
              onMarkDone: (planId) async {
                throw const ApiException(
                    statusCode: 422, message: 'Nicht genug Zutaten.');
              },
            ),
          ),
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
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(
              onMarkDone: (planId) async =>
                  throw StateError('boom, not an ApiException'),
            ),
          ),
        ],
      );

      await tester.tap(find.text('Als gegessen markieren'));
      await tester.pumpAndSettle();

      expect(find.text('Aktion fehlgeschlagen.'), findsOneWidget);
    });

    testWidgets(
        'a second tap while the first request is in flight does not trigger '
        'a second completion call (deterministic Completer control — no '
        'Future.delayed, no timers, no wall-clock timing)', (tester) async {
      // SPEC-020A test hardening: the first `markDone` call resolves ONLY
      // when this test explicitly calls `completer.complete(...)` below —
      // never on a wall-clock delay — so "the first request is still
      // unresolved" is a fact this test directly controls, not something
      // it merely hopes a race lands on.
      var callCount = 0;
      final completer = Completer<MagicTapResult>();
      await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(onMarkDone: (planId) async {
              callCount++;
              return completer.future;
            }),
          ),
        ],
      );

      // Before the first tap: idle CTA, nothing in flight yet.
      expect(find.text('Als gegessen markieren'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(callCount, 0);

      await tester.tap(find.text('Als gegessen markieren'));
      // Exactly one frame — enough for the synchronous `setState(() =>
      // _isCompleting = true)` that runs before the `await` on `markDone`
      // to propagate; `completer.future` is still deliberately unresolved.
      await tester.pump();

      // While the first request is genuinely still pending:
      expect(callCount, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final busyButton = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(busyButton.onPressed, isNull,
          reason: 'the execution button must be disabled while a '
              'completion request is in flight');
      expect(find.textContaining('Guten Appetit'), findsNothing);

      // Second tap attempt while still pending — targets the actual
      // FilledButton (not just its now-absent text label), proving the
      // disabled surface itself receives no actionable callback rather
      // than merely observing that the label disappeared.
      await tester.tap(find.byType(FilledButton));
      await tester.pump();

      expect(callCount, 1,
          reason: 'a tap on the disabled button while the first request '
              'is pending must never start a second markDone call');
      expect(find.byType(CircularProgressIndicator), findsOneWidget,
          reason: 'the original request is still pending');

      // Now explicitly resolve the original (and only) request.
      completer.complete(const MagicTapResult(
        planId: 'plan-1',
        status: 'done',
        loggedKcal: 300,
        deductions: [],
      ));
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
        'tapping the card body/header does NOT trigger markDone — only the '
        'explicit CTA may mutate', (tester) async {
      var callCount = 0;
      final container = await _pump(
        tester,
        action: _action(
          type: NextBestActionType.plannedMeal,
          title: 'Koche heute Bolognese',
          destination: NextBestActionDestination.today,
          planId: 'plan-1',
        ),
        overrides: [
          todayControllerProvider.overrideWith(
            () => _FakeTodayController(onMarkDone: (planId) async {
              callCount++;
              return MagicTapResult(
                planId: planId,
                status: 'done',
                loggedKcal: 300,
                deductions: const [],
              );
            }),
          ),
        ],
      );

      // Tap an unambiguous body/header point — the title text — never the
      // CTA button itself.
      await tester.tap(find.text('Koche heute Bolognese'));
      await tester.pump();

      expect(callCount, 0);
      // The pre-existing navigation-only behavior still fires normally.
      expect(container.read(selectedTabProvider), SavvyTab.today);
    });
  });
}

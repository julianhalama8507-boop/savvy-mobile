import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';
import 'package:savvy/features/today/widgets/macro_donut_card.dart';

/// SPEC-016B — the meal timeline's real "Erledigt" completion affordance
/// (reconnecting `TodayController.markDone`, which SPEC-016A left with no
/// UI caller after `ExpandableMealCard` was removed).
///
/// Overrides `todayControllerProvider` with a controllable fake
/// `TodayController` subclass so `markDone` itself is fully in the test's
/// control (success / failure / in-flight) without needing to also fake
/// the other four domain controllers `syncAllDomains` touches — that
/// cross-domain refresh call itself is pre-existing SPEC-016A/prior
/// behavior, already covered elsewhere (e.g.
/// `nutrition_recalculation_controller_test.dart`'s "confirm() ...
/// invalidates Today/Calories"), not re-verified here.

const _sampleMacros = MacroSummary(
  total: 300, goal: 2000, remaining: 1700, pct: 0.15, over: false,
  carbs: 40, protein: 10, fat: 8, carbsGoal: 200, proteinGoal: 150, fatGoal: 67,
);

MealPlanItem _meal({
  required String id,
  required String status,
  bool unreviewed = false,
}) => MealPlanItem(
      id: id, date: DateTime(2026, 8, 22), slot: 'dinner',
      recipeId: null, status: status, plannedKcal: 300,
      restrictionsUnreviewed: unreviewed,
    );

class _FakeTodayController extends TodayController {
  _FakeTodayController({this.onMarkDone});

  final Future<MagicTapResult> Function(String planId)? onMarkDone;

  @override
  Future<TodayResponse> build() async => TodayResponse.fromJson({
        'workspace_id': 'ws-1', 'date': '2026-08-22', 'day_state': 'IN_PROGRESS',
        'recommendation': {'plan_id': null, 'slot': null, 'recipe': null, 'reason': null},
        'next_best_action': null, 'tiles': <dynamic>[],
        'macros': {
          'total': 300.0, 'goal': 2000, 'remaining': 1700.0, 'pct': 0.15, 'over': false,
          'carbs': 40.0, 'protein': 10.0, 'fat': 8.0,
          'carbs_goal': 200, 'protein_goal': 150, 'fat_goal': 67,
        },
        'plan': <dynamic>[],
      });

  @override
  Future<MagicTapResult> markDone(String planId) {
    if (onMarkDone != null) return onMarkDone!(planId);
    return Future.value(const MagicTapResult(
      planId: 'plan-1', status: 'done', loggedKcal: 300, deductions: [],
    ));
  }
}

Future<void> _pumpTimeline(
  WidgetTester tester, {
  required List<MealPlanItem> plan,
  Future<MagicTapResult> Function(String planId)? onMarkDone,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        todayControllerProvider.overrideWith(
          () => _FakeTodayController(onMarkDone: onMarkDone),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: MacroDonutCard(
            macros: _sampleMacros,
            plan: plan,
            recipeNameFor: (_) => null,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  // Expand the card to reveal the timeline.
  await tester.tap(find.byType(MacroDonutCard));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a pending meal shows the Erledigt affordance', (tester) async {
    await _pumpTimeline(tester, plan: [_meal(id: 'plan-1', status: 'pending')]);
    expect(find.text('Erledigt'), findsOneWidget);
  });

  testWidgets('a done meal does not show the Erledigt affordance', (tester) async {
    await _pumpTimeline(tester, plan: [_meal(id: 'plan-1', status: 'done')]);
    expect(find.text('Erledigt'), findsNothing);
  });

  testWidgets('a skipped meal does not show the Erledigt affordance', (tester) async {
    await _pumpTimeline(tester, plan: [_meal(id: 'plan-1', status: 'skipped')]);
    expect(find.text('Erledigt'), findsNothing);
  });

  testWidgets('tapping Erledigt calls markDone with the real plan id', (tester) async {
    String? calledWith;
    await _pumpTimeline(
      tester,
      plan: [_meal(id: 'plan-abc', status: 'pending')],
      onMarkDone: (planId) async {
        calledWith = planId;
        return const MagicTapResult(
          planId: 'plan-abc', status: 'done', loggedKcal: 300, deductions: [],
        );
      },
    );

    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();

    expect(calledWith, 'plan-abc');
  });

  testWidgets('a second tap while the first is in flight is ignored (double-submit blocked)',
      (tester) async {
    var callCount = 0;
    await _pumpTimeline(
      tester,
      plan: [_meal(id: 'plan-1', status: 'pending')],
      onMarkDone: (planId) async {
        callCount++;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return const MagicTapResult(
          planId: 'plan-1', status: 'done', loggedKcal: 300, deductions: [],
        );
      },
    );

    await tester.tap(find.text('Erledigt'));
    await tester.pump(const Duration(milliseconds: 20));
    // Second tap while the first request is still in flight — the button
    // now shows a spinner instead of the tappable label, so there is
    // nothing named "Erledigt" to hit a second time.
    expect(find.text('Erledigt'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpAndSettle();
    expect(callCount, 1);
  });

  testWidgets('a real failure is shown truthfully, never swallowed', (tester) async {
    await _pumpTimeline(
      tester,
      plan: [_meal(id: 'plan-1', status: 'pending')],
      onMarkDone: (planId) async {
        throw const ApiException(statusCode: 422, message: 'Nicht genug Zutaten.');
      },
    );

    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();

    expect(find.text('Nicht genug Zutaten.'), findsOneWidget);
    // The affordance is usable again after a failure (not stuck busy).
    expect(find.text('Erledigt'), findsOneWidget);
  });

  group('POL-82: restrictions_unreviewed', () {
    test('parses the flag; an older backend without it means "no statement"', () {
      final withFlag = MealPlanItem.fromJson({
        'id': 'a', 'date': '2026-08-22', 'slot': 'dinner', 'status': 'pending',
        'planned_kcal': 300, 'restrictions_unreviewed': true,
      });
      final without = MealPlanItem.fromJson({
        'id': 'b', 'date': '2026-08-22', 'slot': 'dinner', 'status': 'pending',
        'planned_kcal': 300,
      });
      expect(withFlag.restrictionsUnreviewed, isTrue);
      expect(without.restrictionsUnreviewed, isFalse);
    });

    testWidgets('a pending unreviewed meal says so in words, not just colour', (
      tester,
    ) async {
      await _pumpTimeline(
        tester,
        plan: [_meal(id: 'p1', status: 'pending', unreviewed: true)],
      );
      expect(find.textContaining('Verträglichkeit nicht geprüft'), findsOneWidget);
    });

    testWidgets('a done or an unflagged meal carries no such note', (tester) async {
      await _pumpTimeline(
        tester,
        plan: [
          _meal(id: 'p1', status: 'done', unreviewed: true),
          _meal(id: 'p2', status: 'pending'),
        ],
      );
      expect(find.textContaining('Verträglichkeit nicht geprüft'), findsNothing);
    });
  });
}

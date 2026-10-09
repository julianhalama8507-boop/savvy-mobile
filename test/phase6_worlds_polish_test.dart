import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/design/animation_system.dart';
import 'package:savvy/core/design/world_palette.dart';
import 'package:savvy/core/theme/app_colors.dart';
import 'package:savvy/core/widgets/world_surface_card.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/finance_screen.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/widgets/planned_focus_card.dart';

import 'support/nested_overrides.dart';
import 'support/northstar_fixtures.dart';

List<String> _captureHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add(call.arguments as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

// --- Shopping ---------------------------------------------------------------------------------

Future<void> _pumpShopping(
  WidgetTester tester,
  FakeNorthstarRepository repo, {
  Size size = const Size(390, 800),
  double textScale = 1,
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        northstarShoppingRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: reduceMotion,
              ),
              child: child!,
            ),
        home: const NorthstarShoppingScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

FakeNorthstarRepository _shoppingRepo() =>
    FakeNorthstarRepository()
      ..onFetch =
          (scope) async => projectionJson(
            scope: scope.wire,
            complete: false,
            items: [
              projectionItemJson(
                key: 'reis:g',
                name: 'Reis',
                buy: 1000,
                packages: 2,
                packageSize: 500,
                pricePerUnit: 0.004,
                totalPrice: 4.0,
              ),
              projectionItemJson(
                key: 'milch:ml',
                name: 'Milch',
                unit: 'ml',
                buy: 1000,
                packageSize: null,
                packages: null,
                urgency: 'later',
                household: true,
              ),
            ],
          );

// --- Finance ----------------------------------------------------------------------------------

class _FinanceRepo implements FinanceRepository {
  _FinanceRepo({required this.spent});
  final double spent;

  @override
  Future<FinanceStatus> fetchStatus(String workspaceId) async =>
      FinanceStatus.fromJson({
        'budget': 400.0,
        'spent': spent,
        'remaining': 400 - spent,
        'daily_allowance': 10.0,
      });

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
  Future<LedgerStatus> fetchLedger(String workspaceId) async =>
      LedgerStatus.fromJson({
        'current_member_id': 'me',
        'settlements': <Object>[],
      });

  @override
  Future<List<Expense>> fetchExpenses(String workspaceId) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Future<void> _pumpFinance(
  WidgetTester tester, {
  required double spent,
  Size size = const Size(390, 900),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        financeRepositoryProvider.overrideWithValue(_FinanceRepo(spent: spent)),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        ...nestedScreenOverrides(nutrition: false),
      ],
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: const FinanceScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Color _metricColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!.color!;

/// Unmounts after the body so autodispose timers / implicit animations settle
/// before the test invariants run.
void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

void main() {
  group('Shopping polish keeps the business truth', () {
    uiTest('selection is identifiable without colour and haptic is quiet', (
      tester,
    ) async {
      final haptics = _captureHaptics(tester);
      await _pumpShopping(tester, _shoppingRepo());
      expect(haptics, isEmpty);
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .every((c) => c.value == false),
        isTrue,
      );

      await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
      await tester.pump();
      final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
      expect(boxes.where((c) => c.value == true), hasLength(1));
      expect(haptics, ['HapticFeedbackType.selectionClick']);
      expect(find.text('Einkauf abschließen (1)'), findsOneWidget);

      // Selected row uses the stronger surface (a second, non-colour signal
      // is the checkmark above).
      final card = tester.widget<WorldSurfaceCard>(
        find.byKey(const Key('northstar-row-reis:g')),
      );
      expect(card.selected, isTrue);
      expect(card.accent, SavvyWorld.shopping.accent);
      final other = tester.widget<WorldSurfaceCard>(
        find.byKey(const Key('northstar-row-milch:ml')),
      );
      expect(other.selected, isFalse);
    });

    uiTest('unknown price never shows 0, household tag stays visible', (
      tester,
    ) async {
      await _pumpShopping(tester, _shoppingRepo());
      expect(find.text('Preis unbekannt'), findsOneWidget);
      expect(find.textContaining('0,00'), findsNothing);
      expect(find.text('Haushalt'), findsNWidgets(2)); // switch label + badge
      expect(find.text('HEUTE'), findsOneWidget);
      expect(find.text('SPÄTER'), findsOneWidget);
    });

    uiTest('the scope switch exposes selected state and switches scope', (
      tester,
    ) async {
      final repo = _shoppingRepo();
      final haptics = _captureHaptics(tester);
      await _pumpShopping(tester, repo);
      final handle = tester.ensureSemantics();
      final selectedNode = tester.getSemantics(
        find.descendant(
          of: find.byKey(const Key('northstar-scope-control')),
          matching: find.text('Ich'),
        ),
      );
      expect(
        selectedNode.flagsCollection.isSelected.toString(),
        contains('isTrue'),
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('northstar-scope-control')),
          matching: find.text('Haushalt'),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(repo.fetchedScopes.last.wire, 'household');
      expect(haptics, contains('HapticFeedbackType.selectionClick'));
      handle.dispose();
    });

    uiTest('finish sends the identical business payload', (tester) async {
      final repo = _shoppingRepo();
      await _pumpShopping(tester, repo);
      await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();

      final json = repo.finishRequests.single.toJson();
      final line = (json['lines'] as List).single as Map;
      expect(json['scope'], 'personal');
      expect(line['product_key'], 'reis');
      expect(line['amount'], 1000);
      expect(line['unit'], 'g');
      expect(line['price_per_unit'], isNull, reason: 'estimate is never paid');
      expect(line['allocations'], [
        {'need_id': 'need-reis:g', 'amount': 1000.0},
      ]);
      // One-shot confirmation of the accepted Finish, no receipt state.
      expect(find.text('Einkauf abgeschlossen.'), findsOneWidget);
    });

    uiTest('a failed finish gives no success confirmation or haptic', (
      tester,
    ) async {
      final repo =
          _shoppingRepo()
            ..onFinish = (_) async => throw serverError('Konflikt');
      await _pumpShopping(tester, repo);
      await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
      await tester.pump();
      final haptics = _captureHaptics(tester);
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Einkauf abgeschlossen.'), findsNothing);
      expect(haptics.contains('HapticFeedbackType.lightImpact'), isFalse);
      expect(find.text('Konflikt'), findsOneWidget);
    });

    uiTest('reduced motion: selection and finish still work', (tester) async {
      final repo = _shoppingRepo();
      await _pumpShopping(tester, repo, reduceMotion: true);
      await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
      await tester.pump();
      expect(find.text('Einkauf abschließen (1)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('northstar-finish-button')));
      await tester.pump();
      await tester.pump();
      expect(repo.finishRequests, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.0, 2.0]) {
      uiTest('lays out at 320x568, text scale $scale, with a selection', (
        tester,
      ) async {
        await _pumpShopping(
          tester,
          _shoppingRepo(),
          size: const Size(320, 568),
          textScale: scale,
        );
        await tester.tap(find.byKey(const Key('northstar-row-reis:g')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        // The footer sits below the list, never over it.
        final footer = tester.getRect(
          find.byKey(const Key('northstar-finish-button')),
        );
        expect(footer.bottom, lessThanOrEqualTo(568));
      });
    }
  });

  group('Finance keeps its semantic colours inside a red world', () {
    uiTest('overspend stays error, within budget stays success', (
      tester,
    ) async {
      await _pumpFinance(tester, spent: 450);
      expect(_metricColor(tester, '-50.00 €'), AppColors.error);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));

      await _pumpFinance(tester, spent: 100);
      expect(_metricColor(tester, '300.00 €'), AppColors.success);
      expect(AppColors.error, isNot(AppColors.success));
    });

    uiTest('the add-expense entry is framed in the Finance red', (
      tester,
    ) async {
      await _pumpFinance(tester, spent: 100);
      final fab = tester.widget<Container>(
        find.byKey(const Key('finance-add-expense-fab')),
      );
      final colors =
          ((fab.decoration! as BoxDecoration).gradient! as LinearGradient)
              .colors;
      expect(colors.first, SavvyWorld.finance.accent);
      expect(SavvyWorld.finance.accent, AppColors.red);
      expect(find.text('Ausgabe'), findsOneWidget);
    });

    uiTest('Finance exposes no root-level administrative icons', (
      tester,
    ) async {
      await _pumpFinance(tester, spent: 100);
      for (final tip in [
        'Einstellungen',
        'Profil',
        'Haushalt / WG verwalten',
        'Abmelden',
        'Test-Reset (nur Debug)',
      ]) {
        expect(find.byTooltip(tip), findsNothing, reason: tip);
      }
      expect(find.byType(AppBar), findsNothing);
    });

    uiTest('lays out at 320x568 with 2x text', (tester) async {
      await _pumpFinance(
        tester,
        spent: 450,
        size: const Size(320, 568),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Dashboard hierarchy', () {
    uiTest('the planned meal card carries the green Dashboard accent', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: PlannedFocusCard(
                focus: const TodayPlannedFocus(
                  mealId: 'm1',
                  recipeId: 'r1',
                  name: 'Protein-Pasta',
                  slot: 'dinner',
                  servings: 2,
                  overdue: false,
                  ingredientsTotal: 5,
                  ingredientsAvailable: 5,
                  missingIngredientNames: [],
                  makeable: true,
                  otherPendingCount: 0,
                ),
              ),
            ),
          ),
        ),
      );
      final box = tester.widget<Container>(
        find.byKey(const ValueKey('planned-focus-card')),
      );
      final deco = box.decoration! as BoxDecoration;
      expect(
        ((deco.border! as Border).top.color),
        SavvyWorld.dashboard.accent.withValues(alpha: 0.35),
      );
      expect(SavvyWorld.dashboard.accent, AppColors.green);
      expect(find.text('Protein-Pasta'), findsOneWidget);
    });
  });

  group('motion primitives lifecycle', () {
    for (final reduce in [true, false]) {
      testWidgets('PopOnChange mounts, changes and unmounts cleanly '
          '(reduced motion: $reduce)', (tester) async {
        Widget build(bool trigger) => MaterialApp(
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduce),
                child: child!,
              ),
          home: PopOnChange(trigger: trigger, child: const Text('x')),
        );
        await tester.pumpWidget(build(false));
        await tester.pumpWidget(build(true));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}

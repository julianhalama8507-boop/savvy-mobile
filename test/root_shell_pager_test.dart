import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/app/root_shell.dart';
import 'package:savvy/app/world_shell.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/widgets/universal_command_launcher.dart';
import 'package:savvy/features/finance/finance_screen.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';
import 'package:savvy/features/today/today_screen.dart';

import 'support/nested_overrides.dart';
import 'support/northstar_fixtures.dart';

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

Future<ProviderContainer> _pumpShell(
  WidgetTester tester, {
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      activeWorkspaceIdProvider.overrideWithValue('ws-shell'),
      ...nestedScreenOverrides(
        kitchen: false,
        nutrition: false,
        includeToday: true,
      ),
      northstarShoppingRepositoryProvider.overrideWithValue(
        FakeNorthstarRepository(),
      ),
      financeControllerProvider.overrideWith(_CountingFinance.new),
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
              ).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
        home: const RootShell(),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// Bounded pumps: Today's loading spinner never settles.
Future<void> _settle(WidgetTester tester) async {
  // Programmatic moves animate (Motion.world); two bounded pumps cover it.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Finder get _pager => find.descendant(
  of: find.byType(WorldShell),
  matching: find.byType(PageView),
);

Finder _nav(String label) =>
    find.descendant(of: find.byType(WorldNavBar), matching: find.text(label));

double _page(WidgetTester tester) =>
    tester.widget<PageView>(_pager).controller!.page!;

Future<void> _swipeNext(WidgetTester tester) async {
  await tester.fling(_pager, const Offset(-350, 0), 1500);
  await _settle(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => _CountingFinance.activations = 0);

  testWidgets(
    'three root destinations in order, Dashboard selected by default',
    (tester) async {
      final container = await _pumpShell(tester);

      final nav = tester.widget<WorldNavBar>(find.byType(WorldNavBar));
      expect(nav.destinations.map((d) => d.label).toList(), [
        'Heute',
        'Einkauf',
        'Finanzen',
      ]);
      expect(nav.currentIndex, 0);
      expect(container.read(selectedTabProvider), SavvyTab.dashboard);
      expect(_page(tester), 0);
      expect(_nav('Ernährung'), findsNothing);
      expect(_nav('Küche'), findsNothing);
      await _unmount(tester);
    },
  );

  testWidgets('the real PageView holds exactly Today, Shopping and Finance', (
    tester,
  ) async {
    await _pumpShell(tester);

    final pageView = tester.widget<PageView>(_pager);
    final delegate = pageView.childrenDelegate as SliverChildListDelegate;
    expect(delegate.children, hasLength(3));
    final types = [
      for (final c in delegate.children) (c as dynamic).child.child.runtimeType,
    ];
    expect(types, [TodayScreen, NorthstarShoppingScreen, FinanceScreen]);
    // Nutrition and Kitchen are nested routes, never root pages.
    expect(
      types.map((t) => t.toString()),
      isNot(anyOf(contains('CaloriesScreen'), contains('KitchenScreen'))),
    );
    await _unmount(tester);
  });

  testWidgets('swipes Dashboard → Shopping → Finance update the provider', (
    tester,
  ) async {
    final container = await _pumpShell(tester);

    await _swipeNext(tester);
    expect(_page(tester), 1);
    expect(container.read(selectedTabProvider), SavvyTab.shopping);

    await _swipeNext(tester);
    expect(_page(tester), 2);
    expect(container.read(selectedTabProvider), SavvyTab.finance);
    await _unmount(tester);
  });

  testWidgets('tapping navigation moves the pager and provider back', (
    tester,
  ) async {
    final container = await _pumpShell(tester);
    await _swipeNext(tester);
    await _swipeNext(tester);
    expect(container.read(selectedTabProvider), SavvyTab.finance);

    await tester.tap(_nav('Heute'));
    await _settle(tester);
    expect(_page(tester), 0);
    expect(container.read(selectedTabProvider), SavvyTab.dashboard);
    await _unmount(tester);
  });

  testWidgets('programmatic selection moves the real PageView', (tester) async {
    final container = await _pumpShell(tester);

    container.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
    await _settle(tester);
    expect(_page(tester), 1);
    expect(find.byType(NorthstarShoppingScreen), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('the command dock stays present across root pages', (
    tester,
  ) async {
    final container = await _pumpShell(tester);
    final dock = find.byKey(const Key('universal-command-launcher'));
    expect(find.byType(UniversalCommandLauncher), findsOneWidget);
    expect(dock, findsOneWidget);

    for (final tab in [
      SavvyTab.shopping,
      SavvyTab.finance,
      SavvyTab.dashboard,
    ]) {
      container.read(selectedTabProvider.notifier).select(tab);
      await _settle(tester);
      expect(dock, findsOneWidget, reason: '$tab');
    }
    await _unmount(tester);
  });

  testWidgets('Finance activation refresh fires when Finance is re-entered', (
    tester,
  ) async {
    final container = await _pumpShell(tester);

    // First visit: Finance builds lazily, its own load is the first load.
    container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
    await _settle(tester);
    expect(_CountingFinance.activations, 0);

    container.read(selectedTabProvider.notifier).select(SavvyTab.dashboard);
    await _settle(tester);
    container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
    await _settle(tester);
    expect(_CountingFinance.activations, 1);
    await _unmount(tester);
  });

  testWidgets('reduced motion: programmatic moves jump, swipes work and '
      'unmounting raises no lifecycle assertion', (tester) async {
    final container = await _pumpShell(tester, reduceMotion: true);

    container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
    await tester.pump();
    expect(_page(tester), 2, reason: 'reduced motion jumps immediately');

    await tester.tap(_nav('Heute'));
    await _settle(tester);
    expect(_page(tester), 0);
    expect(container.read(selectedTabProvider), SavvyTab.dashboard);

    await _swipeNext(tester);
    expect(container.read(selectedTabProvider), SavvyTab.shopping);

    await _unmount(tester);
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/settings/preferences/learned_preferences.dart';
import 'package:savvy/features/settings/preferences/preferences_screen.dart';
import 'package:savvy/features/settings/settings_screen.dart';

import 'support/northstar_meal_fixtures.dart';

void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
  });
}

class _FinanceController extends FinanceController {
  @override
  Future<FinanceOverview> build() async => FinanceOverview(
    status: FinanceStatus.fromJson(const {
      'budget': 400.0,
      'spent': 87.5,
      'remaining': 312.5,
      'daily_allowance': 12.0,
    }),
    efficiency: const Efficiency(
      consumedEur: 0,
      wastedEur: 0,
      efficiencyPct: 1.0,
      wasteTrackingAvailable: false,
      spendingLast7Days: [],
    ),
    ledgerStatus: const LedgerStatus(currentMemberId: '', entries: []),
  );

  @override
  Future<void> refresh() async {}
}

class _FailingProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => throw Exception('offline');
}

class _FinanceRepo implements FinanceRepository {
  final List<double> budgets = [];

  @override
  Future<void> updateBudget(String workspaceId, double monthlyBudget) async =>
      budgets.add(monthlyBudget);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _PrefsRepo implements PreferencesRepository {
  final List<({String key, IngredientStance stance})> corrections = [];
  Map<String, dynamic> body = {
    'ingredients': [
      {
        'subject_type': 'ingredient',
        'subject_key': 'brokkoli',
        'display_name': 'Brokkoli',
        'state': 'leaning_disliked',
        'explicit': false,
        'score': -0.4,
        'confidence': 0.6,
        'event_count': 3,
      },
    ],
    'recipes': [],
    'note': 'Abgeleitet aus deinen Handlungen.',
  };

  @override
  Future<LearnedPreferences> fetchLearned(String workspaceId) async =>
      LearnedPreferences.fromJson(body);

  @override
  Future<void> correctIngredient(
    String workspaceId, {
    required String productKey,
    required IngredientStance stance,
  }) async {
    corrections.add((key: productKey, stance: stance));
    body = {
      ...body,
      'ingredients': [
        {
          ...(body['ingredients'] as List).first as Map<String, dynamic>,
          'state': 'liked',
          'explicit': true,
        },
      ],
    };
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required List<Override> overrides,
  double textScale = 1,
  Size size = const Size(390, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        ...overrides,
      ],
      child: MaterialApp(
        builder:
            (context, c) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: c!,
            ),
        home: home,
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

void main() {
  late FakeMealRepository meals;
  late _FinanceRepo financeRepo;

  List<Override> settingsOverrides() => [
    northstarMealRepositoryProvider.overrideWithValue(meals),
    financeControllerProvider.overrideWith(_FinanceController.new),
    financeRepositoryProvider.overrideWithValue(financeRepo),
    profileControllerProvider.overrideWith(_FailingProfile.new),
  ];

  setUp(() {
    meals = FakeMealRepository();
    financeRepo = _FinanceRepo();
  });

  uiTest('renders every section with 2x text at 320x568 without overflow', (
    tester,
  ) async {
    await _pump(
      tester,
      const SettingsScreen(),
      overrides: settingsOverrides(),
      textScale: 2,
      size: const Size(320, 568),
    );
    for (final key in [
      'settings-account',
      'settings-household',
      'settings-nutrition',
      'settings-budget',
      'settings-meal-prep',
      'settings-preferences',
      'settings-repair',
    ]) {
      await tester.scrollUntilVisible(
        find.byKey(Key(key)),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
    }
    expect(tester.takeException(), isNull);
  });

  uiTest(
    'Settings hosts Profile, Household, Logout and the debug Test-Reset that left Finance',
    (tester) async {
      await _pump(
        tester,
        const SettingsScreen(),
        overrides: settingsOverrides(),
      );
      expect(find.byKey(const Key('settings-account')), findsOneWidget);
      expect(find.text('Abmelden'), findsOneWidget);
      expect(find.byKey(const Key('settings-household')), findsOneWidget);
      // kDebugMode is true under `flutter test`; release builds tree-shake it.
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-dev-reset')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('settings-dev-reset')), findsOneWidget);
    },
  );

  uiTest(
    'meal prep switch persists enabled with one follow-up day and shows the notice',
    (tester) async {
      await _pump(
        tester,
        const SettingsScreen(),
        overrides: settingsOverrides(),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-meal-prep-switch')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const Key('settings-meal-prep-notice')),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('settings-meal-prep-notice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings-meal-prep-days-1')), findsNothing);

      await tester.tap(find.byKey(const Key('settings-meal-prep-switch')));
      await tester.pump();
      await tester.pump();
      expect(meals.prepSaves, [(enabled: true, days: 1)]);

      await tester.tap(find.byKey(const Key('settings-meal-prep-days-3')));
      await tester.pump();
      await tester.pump();
      expect(meals.prepSaves.last, (enabled: true, days: 3));
      expect(find.byKey(const Key('settings-meal-prep-days-4')), findsNothing);

      await tester.tap(find.byKey(const Key('settings-meal-prep-switch')));
      await tester.pump();
      await tester.pump();
      expect(meals.prepSaves.last, (enabled: false, days: 0));
    },
  );

  uiTest('budget edit sends the parsed value and rejects non-positive input', (
    tester,
  ) async {
    await _pump(tester, const SettingsScreen(), overrides: settingsOverrides());
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-budget-edit')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('400,00 € pro Monat'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-budget-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('settings-budget-field')), '0');
    await tester.tap(find.byKey(const Key('settings-budget-save')));
    await tester.pumpAndSettle();
    expect(financeRepo.budgets, isEmpty);

    await tester.enterText(
      find.byKey(const Key('settings-budget-field')),
      '350,5',
    );
    await tester.tap(find.byKey(const Key('settings-budget-save')));
    await tester.pumpAndSettle();
    expect(financeRepo.budgets, [350.5]);
  });

  uiTest('preferences are shown with provenance and can be corrected', (
    tester,
  ) async {
    final repo = _PrefsRepo();
    await _pump(
      tester,
      const PreferencesScreen(),
      overrides: [preferencesRepositoryProvider.overrideWithValue(repo)],
    );
    expect(find.text('Brokkoli'), findsOneWidget);
    expect(find.textContaining('abgeleitet'), findsWidgets);

    await tester.tap(find.byKey(const Key('preference-like-brokkoli')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(repo.corrections, [
      (key: 'brokkoli', stance: IngredientStance.like),
    ]);
    expect(find.textContaining('von dir gesagt'), findsOneWidget);
  });

  uiTest('preferences empty state is truthful, not an error', (tester) async {
    final repo =
        _PrefsRepo()..body = {'ingredients': [], 'recipes': [], 'note': ''};
    await _pump(
      tester,
      const PreferencesScreen(),
      overrides: [preferencesRepositoryProvider.overrideWithValue(repo)],
    );
    expect(find.byKey(const Key('preferences-empty')), findsOneWidget);
  });
}

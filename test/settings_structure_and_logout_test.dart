import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/cache/resolution_cache.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/finance/data/finance_repository.dart';
import 'package:savvy/features/finance/finance_world_card.dart';
import 'package:savvy/features/finance/models/finance_models.dart';
import 'package:savvy/features/finance/state/finance_controller.dart';
import 'package:savvy/features/integrations/models/integration_models.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/profile/state/profile_controller.dart';
import 'package:savvy/features/settings/settings_screen.dart';
import 'package:savvy/features/undo/undo_controller.dart';

import 'support/northstar_meal_fixtures.dart';

SessionData _session() => const SessionData(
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

/// The REAL logout state transition without network or secure storage.
class _Session extends SessionController {
  int logouts = 0;

  @override
  Future<SessionData?> build() async => _session();

  @override
  Future<void> logout() async {
    logouts++;
    state = const AsyncData<SessionData?>(null);
  }
}

class _Finance extends FinanceController {
  @override
  Future<FinanceOverview> build() async => FinanceOverview(
    status: FinanceStatus.fromJson(const {
      'budget': 400.0,
      'spent': 10.0,
      'remaining': 390.0,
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
}

class _FailingProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => throw Exception('offline');
}

class _FinanceRepo implements FinanceRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      northstarMealRepositoryProvider.overrideWithValue(FakeMealRepository()),
      financeControllerProvider.overrideWith(_Finance.new),
      financeRepositoryProvider.overrideWithValue(_FinanceRepo()),
      profileControllerProvider.overrideWith(_FailingProfile.new),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  return container;
}

void main() {
  testWidgets('every signed Settings category is reachable', (tester) async {
    await _pump(tester);
    // Profil - Haushalt - Nutrition - Budget - Meal Prep - Präferenzen - Repair - Abmelden,
    // in the order they appear on screen (top to bottom).
    final sections = <(String label, String key, Pattern? text)>[
      ('KONTO', 'settings-account', 'Konto & Profil'),
      ('KONTO', 'settings-logout', 'Abmelden'),
      ('HAUSHALT', 'settings-household', 'Haushalt / WG'),
      ('ERNÄHRUNG', 'settings-nutrition', null),
      ('BUDGET', 'settings-budget', null),
      ('MEAL PREP', 'settings-meal-prep', null),
      ('PRÄFERENZEN', 'settings-preferences', RegExp('gelernt|Pr.ferenzen')),
      ('REPARATUR', 'settings-repair', 'Vorrat'),
    ];
    Future<void> reveal(Finder finder, String what) async {
      if (finder.evaluate().isNotEmpty) return;
      try {
        await tester.scrollUntilVisible(
          finder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      } on StateError {
        fail('Settings entry "$what" is not reachable');
      }
    }

    for (final (label, key, text) in sections) {
      await reveal(find.text(label), label);
      expect(find.text(label), findsOneWidget, reason: label);
      await reveal(find.byKey(Key(key)), key);
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      if (text != null) {
        expect(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.textContaining(text),
          ),
          findsWidgets,
          reason: '$key is labelled $text',
        );
      }
    }
  });

  testWidgets(
    'Profile, Household and Logout are one tap away inside Settings',
    (tester) async {
      await _pump(tester);
      for (final key in [
        'settings-account',
        'settings-household',
        'settings-logout',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
    },
  );

  testWidgets(
    'the Finance card carries none of Settings / Profil / Haushalt / Abmelden',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          sessionControllerProvider.overrideWith(_Session.new),
          financeControllerProvider.overrideWith(_Finance.new),
          financeRepositoryProvider.overrideWithValue(_FinanceRepo()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: FinanceWorldCard(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      for (final tip in [
        'Profil',
        'Haushalt / WG verwalten',
        'Abmelden',
        'Einstellungen',
      ]) {
        expect(find.byTooltip(tip), findsNothing, reason: tip);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'Abmelden uses the canonical logout and clears the Undo and the scoped cache',
    (tester) async {
      final container = await _pump(tester);
      container.listen(undoControllerProvider, (_, _) {});
      container.listen(resolutionCacheProvider, (_, _) {});
      container
          .read(undoControllerProvider.notifier)
          .register(label: 'Milch', revert: () async {});
      container
          .read(resolutionCacheProvider)
          .putBarcode(
            const ProductLookupResult(
              found: true,
              barcode: '4001',
              productName: 'Hafermilch',
            ),
          );
      expect(container.read(undoControllerProvider).visible, isTrue);
      expect(container.read(resolutionCacheProvider).length, 1);

      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-logout')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('settings-logout')));
      await tester.pumpAndSettle();
      expect(find.text('Abmelden?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Abmelden'));
      await tester.pump();
      await tester.pump();

      expect(
        (container.read(sessionControllerProvider.notifier) as _Session)
            .logouts,
        1,
      );
      expect(container.read(sessionControllerProvider).valueOrNull, isNull);
      expect(
        container.read(undoControllerProvider).visible,
        isFalse,
        reason: 'Undo cleared on logout',
      );
      expect(
        container.read(resolutionCacheProvider).length,
        0,
        reason: 'scoped cache cleared on logout',
      );
      await tester.pump(const Duration(seconds: 12));
    },
  );

  testWidgets('cancelling the logout dialog changes nothing', (tester) async {
    final container = await _pump(tester);
    container.listen(undoControllerProvider, (_, _) {});
    container
        .read(undoControllerProvider.notifier)
        .register(label: 'Milch', revert: () async {});

    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-logout')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('settings-logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await tester.pumpAndSettle();

    expect(
      (container.read(sessionControllerProvider.notifier) as _Session).logouts,
      0,
    );
    expect(container.read(undoControllerProvider).visible, isTrue);
    container.read(undoControllerProvider.notifier).clear();
  });
}

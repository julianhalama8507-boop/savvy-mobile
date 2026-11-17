import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/premium/screens/proof_and_ready_screens.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';

import 'support/fake_session_controller.dart';

/// A fixed-state stand-in so [PremiumReadyScreen] can be pumped with a chosen
/// draft without touching SharedPreferences or the network -- `build()` is
/// overridden directly, `super.build()` (which reads the local cache) is
/// never called.
class _FixedFlowController extends OnboardingFlowController {
  _FixedFlowController(this._fixed);
  final OnboardingFlowState _fixed;

  @override
  OnboardingFlowState build() => _fixed;
}

Future<void> _pumpReady(WidgetTester tester, OnboardingDraft draft) async {
  tester.view.physicalSize = const Size(900, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final fixed = OnboardingFlowState(step: OnboardingStep.ready, draft: draft);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionControllerProvider.overrideWith(FakeSessionController.new),
        onboardingFlowProvider.overrideWith(() => _FixedFlowController(fixed)),
      ],
      child: const MaterialApp(home: PremiumReadyScreen()),
    ),
  );
  // The summary rows fade in on a staggered delay.
  await tester.pumpAndSettle(const Duration(seconds: 6));
}

const _confirmedBaseline =
    ConfirmedBaseline(dailyCalories: 2000, proteinG: 120, carbsG: 220, fatG: 60);

/// Premium Onboarding V2 "Ready" summary. These cases carry over the truthful-
/// claims invariants that used to be pinned on the removed V1 `ReadyStep`
/// (`ready_step_test.dart`): a nutrition target is only named once it was
/// actually confirmed, an unset budget is never presented as a persisted one,
/// and the screen never claims something is "saved"/"prepared" that is not.
void main() {
  group('PremiumReadyScreen -- calorie target only after a confirmed baseline', () {
    testWidgets('shows the confirmed calorie figure and the dietary preference',
        (tester) async {
      await _pumpReady(
        tester,
        const OnboardingDraft(
          confirmedBaseline: _confirmedBaseline,
          dietaryPreference: DietaryPreference.vegetarian,
        ),
      );

      expect(find.text('Kalorienziel: 2000 kcal'), findsOneWidget);
      expect(find.textContaining('Vegetarisch'), findsOneWidget);
    });

    testWidgets('shows no calorie line when nothing was confirmed', (tester) async {
      await _pumpReady(tester, const OnboardingDraft());

      expect(find.textContaining('kcal'), findsNothing,
          reason: 'must never claim a nutrition target the user never confirmed');
    });
  });

  group('PremiumReadyScreen -- budget is truthful', () {
    testWidgets('shows the monthly budget when one was set', (tester) async {
      await _pumpReady(tester, const OnboardingDraft(monthlyBudget: 350));

      expect(find.text('Budget: 350 € / Monat'), findsOneWidget);
    });

    testWidgets('says the budget is not set when it was skipped', (tester) async {
      await _pumpReady(tester, const OnboardingDraft());

      expect(find.text('Budget: noch nicht festgelegt'), findsOneWidget);
      expect(find.textContaining('€ / Monat'), findsNothing);
    });
  });

  group('PremiumReadyScreen -- no claims about unbuilt features', () {
    testWidgets('never claims anything was saved/prepared or mentions voice/AI',
        (tester) async {
      await _pumpReady(
        tester,
        const OnboardingDraft(
          householdName: 'WG Sonnenallee',
          kickstartKeys: {'milk', 'eggs'},
          inviteGenerated: true,
          inviteUrl: 'https://savvy.app/join/abc',
        ),
      );

      expect(find.textContaining('gespeichert'), findsNothing);
      expect(find.textContaining('vorbereitet'), findsNothing);
      expect(find.textContaining('Einladungslink'), findsNothing);
      expect(find.textContaining('Sprache'), findsNothing);
      expect(find.textContaining('KI'), findsNothing);
    });

    testWidgets('renders the completion headline for the signed-in user',
        (tester) async {
      await _pumpReady(tester, const OnboardingDraft());

      expect(find.text('POLAWARE ist bereit, Test User.'), findsOneWidget);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/onboarding/steps/ready_step.dart';

/// A fixed-state stand-in so [ReadyStep] can be pumped with a chosen draft
/// without touching SharedPreferences or the network at all -- `build()` is
/// overridden directly, `super.build()` (which reads the local cache) is
/// never called.
class _FixedFlowController extends OnboardingFlowController {
  _FixedFlowController(this._fixed);
  final OnboardingFlowState _fixed;

  @override
  OnboardingFlowState build() => _fixed;
}

Future<void> pumpReadyStep(WidgetTester tester, OnboardingDraft draft) {
  final fixed = OnboardingFlowState(step: OnboardingStep.ready, draft: draft);
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        onboardingFlowProvider.overrideWith(() => _FixedFlowController(fixed)),
      ],
      child: const MaterialApp(home: Scaffold(body: ReadyStep())),
    ),
  );
}

const _confirmedBaseline =
    ConfirmedBaseline(dailyCalories: 2000, proteinG: 120, carbsG: 220, fatG: 60);

/// SPEC-011C correction pass (CTO finding 6) — this whole file was rewritten
/// against the truthful-claims wording in the corrected `ready_step.dart`:
/// nutrition/budget (genuinely backend-persisted) keep confident "done"
/// copy; household/kickstart (local draft only, never sent to any backend
/// endpoint in this SPEC) are now phrased as selections/notes, never as
/// something "saved"/"prepared". `calorieGoal` no longer exists — the
/// nutrition line now reads from `confirmedBaseline`.
void main() {
  group('ReadyStep -- nutrition line only appears once a baseline was actually confirmed', () {
    testWidgets('shows the confirmed calorie figure when a baseline was confirmed',
        (tester) async {
      const draft = OnboardingDraft(
        confirmedBaseline: _confirmedBaseline,
        dietaryPreference: DietaryPreference.vegetarian,
      );
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('2000 kcal'), findsOneWidget);
      expect(find.textContaining('Vegetarisch'), findsOneWidget);
    });

    testWidgets('shows no nutrition line at all when nothing was confirmed',
        (tester) async {
      const draft = OnboardingDraft();
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('kcal'), findsNothing,
          reason: 'must never claim a nutrition target the user never confirmed');
    });
  });

  group('ReadyStep -- budget always shown (genuinely persisted every time Ready is real)', () {
    testWidgets('shows the monthly budget line', (tester) async {
      const draft = OnboardingDraft(monthlyBudget: 350);
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('350'), findsOneWidget);
      expect(find.textContaining('€ / Monat'), findsOneWidget);
    });
  });

  group('ReadyStep -- household is truthfully framed as a local selection (finding 6)', () {
    testWidgets('always shows the household row, worded as "ausgewählt" not "gespeichert"',
        (tester) async {
      const draft = OnboardingDraft(householdName: 'WG Sonnenallee');
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('WG Sonnenallee'), findsOneWidget);
      expect(find.textContaining('ausgewählt'), findsOneWidget);
      expect(find.textContaining('gespeichert'), findsNothing,
          reason: 'household name/model is never persisted to any backend '
              'endpoint by this SPEC — the copy must not imply it was saved');
    });
  });

  group('ReadyStep -- Kickstart is truthfully framed as not-yet-synchronized (finding 6)', () {
    testWidgets('does not claim Kickstart items were configured when none were picked',
        (tester) async {
      const draft = OnboardingDraft(kickstartKeys: {});
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Kühlschrank'), findsNothing);
    });

    testWidgets('shows the Kickstart line worded as "vorgemerkt", never "vorbereitet"',
        (tester) async {
      const draft = OnboardingDraft(kickstartKeys: {'milk', 'eggs'});
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('2 Artikel'), findsOneWidget);
      expect(find.textContaining('vorgemerkt'), findsOneWidget);
      expect(find.textContaining('vorbereitet'), findsNothing,
          reason: 'the Inventory HTTP router is out of scope for SPEC-011C — '
              'nothing was actually added to the fridge, so the copy must '
              'not claim it was');
    });
  });

  group('ReadyStep -- invite line only when a real link was generated', () {
    testWidgets('does not show an invite line unless one was actually generated',
        (tester) async {
      const draft = OnboardingDraft(); // inviteGenerated defaults to false
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Einladungslink'), findsNothing);
    });

    testWidgets('shows the invite line once a real link was generated',
        (tester) async {
      const draft = OnboardingDraft(
        inviteGenerated: true,
        inviteUrl: 'https://savvy.app/join/abc',
      );
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Einladungslink'), findsOneWidget);
    });
  });

  group('ReadyStep -- no claims about unbuilt features', () {
    testWidgets('never mentions voice/AI features -- nothing to claim there',
        (tester) async {
      const draft = OnboardingDraft();
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Sprache'), findsNothing);
      expect(find.textContaining('KI'), findsNothing);
    });

    testWidgets('renders the completion headline', (tester) async {
      const draft = OnboardingDraft();
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.text('POLAWARE ist bereit.'), findsOneWidget);
    });
  });
}

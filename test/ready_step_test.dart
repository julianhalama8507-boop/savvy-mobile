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

void main() {
  group('ReadyStep -- only genuinely configured systems are summarized', () {
    testWidgets('always shows nutrition, household, and budget (always submitted)',
        (tester) async {
      const draft = OnboardingDraft(
        householdName: 'WG Sonnenallee',
        calorieGoal: 2000,
      );
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('2000 kcal'), findsOneWidget);
      expect(find.textContaining('WG Sonnenallee'), findsOneWidget);
      expect(find.textContaining('€ / Monat'), findsOneWidget);
    });

    testWidgets('does not claim Kickstart items were configured when none were picked',
        (tester) async {
      const draft = OnboardingDraft(kickstartKeys: {});
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Kühlschrank vorbereitet'), findsNothing);
    });

    testWidgets('shows the Kickstart line once items were actually picked',
        (tester) async {
      const draft = OnboardingDraft(kickstartKeys: {'milk', 'eggs'});
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('2 Artikel'), findsOneWidget);
      expect(find.textContaining('Kühlschrank vorbereitet'), findsOneWidget);
    });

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

    testWidgets('never mentions voice/AI features -- nothing to claim there',
        (tester) async {
      const draft = OnboardingDraft();
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.textContaining('Sprache'), findsNothing);
      expect(find.textContaining('KI'), findsNothing);
    });

    testWidgets('renders the completion headline',
        (tester) async {
      const draft = OnboardingDraft();
      await pumpReadyStep(tester, draft);
      await tester.pumpAndSettle();

      expect(find.text('Savvy ist bereit.'), findsOneWidget);
    });
  });
}

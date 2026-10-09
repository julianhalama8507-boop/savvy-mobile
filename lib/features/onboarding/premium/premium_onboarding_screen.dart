import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/async_view.dart';
import '../../preauth/widgets/polar_background.dart';
import 'premium_onboarding_stage.dart';
import 'screens/budget_food_safety_screens.dart';
import 'screens/companion_and_goal_screens.dart';
import 'screens/household_reality_screen.dart';
import 'screens/inventory_genesis_screen.dart';
import 'screens/nutrition_screens.dart';
import 'screens/proof_and_ready_screens.dart';

/// POL-57 Phase 5 — the authenticated, onboarding-incomplete root
/// [AppGate] mounts, replacing the legacy multi-step `OnboardingScreen` for
/// every user going through the normal Premium Onboarding V2 flow.
///
/// Owns navigation STAGE only (via [premiumOnboardingStageProvider]) —
/// every canonical answer stays owned by [OnboardingFlowController] and
/// its repositories, exactly as [ui_architecture] requires. A stage
/// transition never calls `Navigator.push`; this widget stays mounted for
/// the whole onboarding session and simply cross-fades between the current
/// stage's screen, mirroring [PreAuthScreen]'s own established pattern.
class PremiumOnboardingScreen extends ConsumerWidget {
  const PremiumOnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stageAsync = ref.watch(premiumOnboardingStageProvider);

    return ColoredBox(
      color: AppColors.polarSkyDeep,
      child: AsyncView<PremiumOnboardingStage>(
        value: stageAsync,
        onRetry: () => ref.invalidate(premiumOnboardingStageProvider),
        loadingBuilder: (context) => const _ResolvingStage(),
        builder:
            (context, stage) => AnimatedSwitcher(
              duration: Motion.world,
              switchInCurve: Motion.emphasizedCurve,
              switchOutCurve: Motion.standardCurve,
              transitionBuilder:
                  (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
              child: KeyedSubtree(
                key: ValueKey(stage),
                child: _screenFor(stage),
              ),
            ),
      ),
    );
  }

  static Widget _screenFor(PremiumOnboardingStage stage) => switch (stage) {
    PremiumOnboardingStage.companion => const CompanionChoiceScreen(),
    PremiumOnboardingStage.primaryGoal => const PrimaryGoalScreen(),
    PremiumOnboardingStage.householdReality => const HouseholdRealityScreen(),
    PremiumOnboardingStage.budget => const BudgetScreen(),
    PremiumOnboardingStage.foodMode => const FoodModeScreen(),
    PremiumOnboardingStage.safety => const SafetyScreen(),
    PremiumOnboardingStage.nutritionGate => const NutritionGateScreen(),
    PremiumOnboardingStage.bodyProfile => const BodyProfileScreen(),
    PremiumOnboardingStage.nutritionBaseline => const NutritionBaselineScreen(),
    PremiumOnboardingStage.inventoryGenesis => const InventoryGenesisScreen(),
    PremiumOnboardingStage.firstProof => const FirstProofScreen(),
    PremiumOnboardingStage.shoppingContinuation =>
      const ShoppingContinuationScreen(),
    PremiumOnboardingStage.calendarOptional => const CalendarOptionalScreen(),
    PremiumOnboardingStage.ready => const PremiumReadyScreen(),
  };
}

/// Brief resolve state while [PremiumOnboardingStageController.build]
/// awaits the experience-profile server resync — see that class's doc
/// comment for why this genuinely needs a moment rather than being
/// derivable synchronously. No artificial delay: this shows for exactly as
/// long as the real network call takes.
class _ResolvingStage extends StatelessWidget {
  const _ResolvingStage();

  @override
  Widget build(BuildContext context) {
    return const Stack(
      fit: StackFit.expand,
      children: [
        PolarBackground(intensity: PolarWorldIntensity.minimal),
        Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: AppColors.calibrationGlow,
          ),
        ),
      ],
    );
  }
}

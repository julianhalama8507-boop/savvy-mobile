import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/design/spacing.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/onboarding_models.dart';
import '../../state/onboarding_flow_controller.dart';
import '../premium_onboarding_stage.dart';
import '../widgets/premium_onboarding_scaffold.dart';

/// POL-57 Phase 5 — Screen 4, Household Reality.
///
/// `solo`/`createShared` go through
/// [OnboardingFlowController.confirmHouseholdReality] (the real
/// `HouseholdRepository.setMode` write for `createShared` — see that
/// method's doc comment for the canonical-adapter it uses; no new backend
/// enum/endpoint). The invite-code path is a small internal sub-view
/// (preview -> explicit confirm -> accept) driven entirely by the already
/// existing [OnboardingFlowController.previewInvitation]/
/// [OnboardingFlowController.acceptPreviewedInvitation] — nothing here
/// calls `chooseHouseholdJoin(joinExisting)` directly; only a real,
/// backend-confirmed acceptance ever sets that choice.
class HouseholdRealityScreen extends ConsumerStatefulWidget {
  const HouseholdRealityScreen({super.key});

  @override
  ConsumerState<HouseholdRealityScreen> createState() =>
      _HouseholdRealityScreenState();
}

class _HouseholdRealityScreenState
    extends ConsumerState<HouseholdRealityScreen> {
  bool _showInviteEntry = false;
  final _tokenController = TextEditingController();

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _choose(HouseholdJoinChoice choice) async {
    final ok = await ref
        .read(onboardingFlowProvider.notifier)
        .confirmHouseholdReality(choice);
    if (!mounted || !ok) return;
    // joinExisting is never reached through this method (see class doc
    // comment) — solo/createShared both still need the Budget screen.
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.budget);
  }

  Future<void> _preview() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) return;
    await ref.read(onboardingFlowProvider.notifier).previewInvitation(token);
  }

  Future<void> _accept() async {
    final accepted =
        await ref
            .read(onboardingFlowProvider.notifier)
            .acceptPreviewedInvitation();
    if (!mounted || !accepted) return;
    // A genuinely joined existing workspace's budget is authoritative —
    // the Budget screen is skipped entirely, not merely non-writing.
    ref
        .read(premiumOnboardingStageProvider.notifier)
        .goTo(PremiumOnboardingStage.foodMode);
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(onboardingFlowProvider);
    final invitation = flow.invitation;
    final theme = Theme.of(context);

    return PremiumOnboardingScaffold(
      stageIndex: 2,
      stageCount: 9,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_showInviteEntry) ...[
              PremiumStageHeader(
                title: 'Wie lebst du gerade?',
                onBack:
                    () =>
                        ref
                            .read(premiumOnboardingStageProvider.notifier)
                            .goBack(),
              ),
              PremiumChoiceTile(
                title: 'Nur für mich',
                selected:
                    flow.draft.householdJoinChoice == HouseholdJoinChoice.solo,
                enabled: !flow.isAdvancing,
                onTap: () => _choose(HouseholdJoinChoice.solo),
              ),
              PremiumChoiceTile(
                title: 'Neuen gemeinsamen Haushalt starten',
                selected:
                    flow.draft.householdJoinChoice ==
                    HouseholdJoinChoice.createShared,
                enabled: !flow.isAdvancing,
                onTap: () => _choose(HouseholdJoinChoice.createShared),
              ),
              const SizedBox(height: Spacing.sm),
              TextButton(
                onPressed:
                    flow.isAdvancing
                        ? null
                        : () => setState(() => _showInviteEntry = true),
                child: const Text('Ich habe einen Einladungscode'),
              ),
              if (flow.stepError != null) ...[
                const SizedBox(height: Spacing.sm),
                Text(
                  flow.stepError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.error,
                  ),
                ),
              ],
            ] else ...[
              PremiumStageHeader(
                title: 'Einladungscode',
                onBack: () => setState(() => _showInviteEntry = false),
              ),
              if (!invitation.isPreviewed) ...[
                TextField(
                  controller: _tokenController,
                  decoration: const InputDecoration(labelText: 'Code'),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _preview(),
                ),
                const SizedBox(height: Spacing.md),
                FilledButton(
                  onPressed:
                      invitation.status == HouseholdInvitationStatus.previewing
                          ? null
                          : _preview,
                  child:
                      invitation.status == HouseholdInvitationStatus.previewing
                          ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4),
                          )
                          : const Text('Vorschau ansehen'),
                ),
              ] else ...[
                Text(
                  'Einladung zu "${invitation.preview!.workspaceName}"',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: Spacing.md),
                FilledButton(
                  onPressed:
                      invitation.status == HouseholdInvitationStatus.accepting
                          ? null
                          : _accept,
                  child:
                      invitation.status == HouseholdInvitationStatus.accepting
                          ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4),
                          )
                          : const Text('Beitreten'),
                ),
              ],
              if (invitation.error != null) ...[
                const SizedBox(height: Spacing.sm),
                Text(
                  invitation.error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.error,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

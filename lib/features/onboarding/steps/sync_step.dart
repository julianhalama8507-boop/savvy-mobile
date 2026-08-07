import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';

/// Step 3 — "Sync": generate a household invite link, or move on without
/// one. This is the one sub-step SPEC-004 explicitly allows skipping
/// ("Invite link generation (or skip)") — the funnel itself stays
/// mandatory, only this one optional action inside it is skippable.
class SyncStep extends ConsumerWidget {
  const SyncStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(onboardingFlowProvider);
    final draft = state.draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);

    return OnboardingStepScaffold(
      title: 'Haushalt einladen',
      subtitle: 'Optional: Teile Savvy mit deinem Haushalt. Du kannst das auch später erledigen.',
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            gradient: AppColors.accentGradient,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.link_rounded, color: Colors.white, size: 28),
              const SizedBox(height: 12),
              Text(
                'Gemeinsamer Haushalt',
                style: theme.textTheme.titleLarge?.copyWith(color: Colors.white),
              ),
              const SizedBox(height: 6),
              Text(
                'Ein Link genügt — Budget, Kühlschrank und Einkaufsliste werden sofort geteilt.',
                style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.9)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (draft.inviteGenerated && draft.inviteUrl != null && draft.inviteUrl!.isNotEmpty)
          _InviteLinkCard(url: draft.inviteUrl!)
        else
          FilledButton.icon(
            onPressed: state.isGeneratingInvite ? null : controller.generateInvite,
            icon: state.isGeneratingInvite
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.add_link_rounded),
            label: Text(state.isGeneratingInvite ? 'Wird erstellt …' : 'Einladungslink erstellen'),
          ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            'Kein Haushalt zum Einladen? Einfach weiter — das lässt sich jederzeit\nin den Einstellungen nachholen.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

class _InviteLinkCard extends StatelessWidget {
  const _InviteLinkCard({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: AppColors.surface,
        border: Border.all(color: AppColors.success.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              url,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy_rounded, size: 18),
            tooltip: 'Kopieren',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Link kopiert')),
              );
            },
          ),
        ],
      ),
    );
  }
}

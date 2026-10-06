import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../models/onboarding_models.dart';
import '../state/onboarding_flow_controller.dart';
import '../widgets/onboarding_step_scaffold.dart';
import '../widgets/spring_selection_tile.dart';

/// Step 4 — "Kickstart": seed the fridge inventory with the 5 curated
/// basics, in one tap.
class KickstartStep extends ConsumerWidget {
  const KickstartStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final controller = ref.read(onboardingFlowProvider.notifier);
    final theme = Theme.of(context);
    final selectedCount = draft.kickstartKeys.length;
    final allSelected = selectedCount == KickstartItem.basics.length;

    return OnboardingStepScaffold(
      title: 'Kühlschrank-Kickstart',
      subtitle: 'Starte mit den 5 häufigsten Basics in deinem Bestand.',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$selectedCount von ${KickstartItem.basics.length} ausgewählt',
                style: theme.textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: allSelected ? null : controller.selectAllBasics,
              icon: const Icon(Icons.bolt_rounded, size: 18),
              label: const Text('Alle 5 auswählen'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...KickstartItem.basics.map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SpringSelectionTile(
              label: item.label,
              emoji: item.emoji,
              selected: draft.kickstartKeys.contains(item.key),
              onTap: () => controller.toggleKickstartItem(item.key),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Der Start braucht mindestens einen echten Artikel in deinem Vorrat. '
          'Eine Auswahl allein zählt erst, wenn der Artikel gespeichert ist.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 24),
        // SPEC-011B Phase 3 — honest "Savvy Intelligence" preview, in the
        // same restrained spirit as VoiceLogSheet (Phase 2): communicates
        // where this is headed without requesting a permission or
        // simulating a capability that isn't wired yet.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: AppColors.surfaceElevated,
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 20,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Bald erkennt POLAWARE per Sprache oder Scan, was in deiner '
                  'Küche steckt, und nutzt das im ganzen System — Rezepte, '
                  'Einkaufsliste, Budget. Noch nicht aktiv; kein Ton wird '
                  'aufgenommen.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

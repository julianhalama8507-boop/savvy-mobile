import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/animation_system.dart';
import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import '../state/onboarding_flow_controller.dart';

/// SPEC-011B Phase 3 — the completion moment.
///
/// SPEC-011C correction pass (CTO finding 6): the CTO's review found that
/// this screen previously implied several things were already "saved" /
/// "prepared" / "synchronized" that, in the current canonical backend
/// flow, are not:
///
///  * Household name/model are never sent to any backend endpoint by this
///    SPEC — there is no household-persistence call anywhere in the
///    onboarding funnel. They exist only in this device's local draft.
///  * Kickstart pantry items are never sent anywhere either — the
///    Inventory HTTP router is not registered on the current backend and
///    is explicitly out of scope for SPEC-011C. Calling them "prepared"
///    in the fridge was false.
///
/// Genuinely persisted data — the confirmed nutrition baseline (`POST
/// .../nutrition-baseline/confirm`) and the budget (`PATCH
/// .../finance/{ws}/budget`) — keep the confident "done" framing (green
/// check). Everything else is shown with a neutral marker and copy that
/// says "ausgewählt"/"vorgemerkt" (selected / noted), never
/// "gespeichert"/"vorbereitet" (saved / prepared), so nothing on this
/// screen claims a persistence that didn't happen.
///
/// SPEC-011F: the invite-link row below is now permanently unreachable —
/// `draft.inviteGenerated` can never become true anymore, since
/// `SyncStep` no longer offers an action that sets it (no invite domain
/// exists end to end; see `OnboardingRepository`'s doc comment). Kept only
/// so an already-cached local draft from before this fix can't surface a
/// stale, now-meaningless link here either.
class ReadyStep extends ConsumerWidget {
  const ReadyStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingFlowProvider).draft;
    final theme = Theme.of(context);
    final baseline = draft.confirmedBaseline;

    final rows = <_SummaryRowData>[
      // Only shown when a baseline was actually confirmed via the backend
      // — never claims a nutrition target the user didn't explicitly
      // confirm. In the real gated flow this is always true by the time
      // Ready is reachable; still handled defensively for isolated
      // testing/preview of this widget.
      if (baseline != null)
        _SummaryRowData(
          icon: Icons.local_fire_department_rounded,
          persisted: true,
          text: draft.dietaryPreference != null
              ? 'Ernährung: ${baseline.dailyCalories} kcal · ${draft.dietaryPreference!.label}'
              : 'Ernährung: ${baseline.dailyCalories} kcal',
        ),
      _SummaryRowData(
        icon: Icons.home_rounded,
        // Not persisted anywhere in this SPEC — see class doc comment.
        persisted: false,
        text: 'Haushalt ausgewählt: ${draft.householdModel.label}'
            '${draft.householdName.trim().isEmpty ? '' : ' · ${draft.householdName.trim()}'}',
      ),
      _SummaryRowData(
        icon: Icons.account_balance_wallet_rounded,
        // POL-57: a skipped budget is genuinely null now — never claim a
        // budget was persisted when the user explicitly left it unset.
        persisted: draft.monthlyBudget != null,
        text: draft.monthlyBudget != null
            ? 'Budget: ${draft.monthlyBudget!.round()} € / Monat'
            : 'Budget: noch nicht festgelegt',
      ),
      if (draft.kickstartKeys.isNotEmpty)
        _SummaryRowData(
          icon: Icons.kitchen_rounded,
          // Not persisted — the Inventory router is out of scope for
          // SPEC-011C (see class doc comment). "vorgemerkt", not
          // "vorbereitet"/"hinzugefügt".
          persisted: false,
          text: '${draft.kickstartKeys.length} Artikel für den Kühlschrank vorgemerkt '
              '— noch nicht synchronisiert',
        ),
      if (draft.inviteGenerated && (draft.inviteUrl?.isNotEmpty ?? false))
        _SummaryRowData(
          icon: Icons.link_rounded,
          // Unreachable in practice (see class doc comment) — nothing
          // sets inviteGenerated anymore. persisted: true would still be
          // accurate if it somehow were true, since the old success path
          // only ever set it after a real backend 2xx.
          persisted: true,
          text: 'Einladungslink für deinen Haushalt erstellt',
        ),
    ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _PopInCheck(),
            const SizedBox(height: Spacing.xl),
            Text('POLAWARE ist bereit.',
                style: theme.textTheme.headlineMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Alles ist eingerichtet — das hier landet direkt in deiner App:',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: Spacing.lg),
            ...List.generate(rows.length, (i) {
              return AppearFadeSlide(
                delay: Duration(milliseconds: 120 + i * 80),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: _SummaryRow(data: rows[i]),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _SummaryRowData {
  const _SummaryRowData({required this.icon, required this.text, required this.persisted});
  final IconData icon;
  final String text;

  /// True only when this row describes something a backend call actually
  /// wrote (nutrition baseline, budget, a real invite link). False for
  /// data that exists only in the local onboarding draft (household,
  /// kickstart) — see [ReadyStep]'s doc comment (CTO finding 6).
  final bool persisted;
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.data});
  final _SummaryRowData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(data.icon, size: 20, color: AppColors.primaryAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(data.text,
                style: theme.textTheme.bodyMedium, textAlign: TextAlign.left),
          ),
          // Persisted data gets the confident "done" checkmark; local-only
          // draft data gets a neutral bookmark instead — never implying a
          // save that never happened (CTO finding 6).
          Icon(
            data.persisted ? Icons.check_circle_rounded : Icons.bookmark_outline_rounded,
            size: 18,
            color: data.persisted ? AppColors.success : AppColors.textMuted,
          ),
        ],
      ),
    );
  }
}

/// A restrained native pop-in for the hero checkmark — one
/// `TweenAnimationBuilder`, no confetti/decorative package.
class _PopInCheck extends StatelessWidget {
  const _PopInCheck();

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.emphasized,
      curve: Motion.pop,
      builder: (context, value, child) => Transform.scale(scale: value, child: child),
      child: Container(
        width: 76,
        height: 76,
        decoration: const BoxDecoration(
          gradient: AppColors.accentGradient,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.check_rounded, color: Colors.white, size: 40),
      ),
    );
  }
}

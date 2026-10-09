import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../recipes/recipes_screen.dart';
import '../models/today_models.dart';
import '../state/today_controller.dart';

/// Today's answer to "what am I cooking, when, and what do I do now?".
///
/// Everything shown comes from the backend's `planned_focus` (the existing
/// MealPlanItem + recipe feasibility). Nothing is invented: no duration is
/// shown (recipes carry none), and an unknown ingredient state shows no
/// "x/y vorhanden" line at all.
class PlannedFocusCard extends ConsumerStatefulWidget {
  const PlannedFocusCard({super.key, required this.focus});

  final TodayPlannedFocus focus;

  @override
  ConsumerState<PlannedFocusCard> createState() => _PlannedFocusCardState();
}

class _PlannedFocusCardState extends ConsumerState<PlannedFocusCard> {
  bool _busy = false;

  static String whenLabel(TodayPlannedFocus f) {
    final slot = switch (f.slot) {
      'breakfast' => 'Frühstück',
      'lunch' => 'Mittagessen',
      'dinner' => 'Abendessen',
      'snack' => 'Snack',
      _ => f.slot,
    };
    if (f.overdue) return 'Noch offen · $slot';
    return switch (f.slot) {
      'breakfast' => 'Heute früh · Frühstück',
      'lunch' => 'Heute Mittag · Mittagessen',
      'dinner' => 'Heute Abend · Abendessen',
      _ => 'Heute · $slot',
    };
  }

  bool get _missing =>
      widget.focus.makeable == false &&
      widget.focus.missingIngredientNames.isNotEmpty;

  String get ctaLabel =>
      _missing
          ? 'Fehlende Zutaten ansehen'
          : widget.focus.recipeId != null
          ? 'Jetzt kochen'
          : 'Als gekocht abhaken';

  Future<void> _primary() async {
    HapticFeedback.selectionClick();
    final f = widget.focus;
    if (_missing) {
      ref.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
      return;
    }
    if (f.recipeId != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RecipesScreen(highlightRecipeId: f.recipeId),
        ),
      );
      return;
    }
    await _markDone();
  }

  Future<void> _markDone() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(todayControllerProvider.notifier)
          .markDone(widget.focus.mealId);
      messenger.showSnackBar(
        SnackBar(content: Text('${widget.focus.name} als gekocht verbucht.')),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is ApiException ? e.message : 'Konnte nicht verbucht werden.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = widget.focus;
    final total = f.ingredientsTotal;
    final available = f.ingredientsAvailable;
    final canMarkDone = f.recipeId != null && !_missing;

    return Container(
      key: const ValueKey('planned-focus-card'),
      padding: const EdgeInsets.all(20),
      // Phase 6: the planned meal reads first — the Dashboard (green) world
      // accent as a restrained wash + border, like the Next Best Action card.
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: SavvyWorld.dashboard.accent.withValues(alpha: 0.35),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            SavvyWorld.dashboard.accent.withValues(alpha: 0.14),
            AppColors.surface,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            whenLabel(f).toUpperCase(),
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            f.name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            [
              '${f.servings} ${f.servings == 1 ? 'Portion' : 'Portionen'}',
              if (total != null && available != null)
                '$available/$total Zutaten vorhanden',
            ].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          if (_missing) ...[
            const SizedBox(height: 4),
            Text(
              'Fehlt: ${f.missingIngredientNames.join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _primary,
              child:
                  _busy
                      ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : Text(ctaLabel),
            ),
          ),
          if (canMarkDone)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _markDone,
                child: const Text('Schon gekocht? Abhaken'),
              ),
            ),
          if (f.otherPendingCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '+${f.otherPendingCount} weitere Mahlzeit${f.otherPendingCount == 1 ? '' : 'en'} heute',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/async_view.dart';
import 'learned_preferences.dart';

/// What POLAWARE has learned about the user, shown transparently and
/// correctable. Corrections are appended as new evidence; nothing is
/// rewritten and the numbers are derived, never edited.
class PreferencesScreen extends ConsumerWidget {
  const PreferencesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final learned = ref.watch(learnedPreferencesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Gelernte Vorlieben')),
      body: SafeArea(
        child: AsyncView<LearnedPreferences>(
          value: learned,
          onRetry: () => ref.invalidate(learnedPreferencesProvider),
          builder: (context, data) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (data.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    data.note,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                ),
              if (data.isEmpty)
                const _Empty()
              else ...[
                if (data.ingredients.isNotEmpty) ...[
                  const _Header('ZUTATEN'),
                  for (final p in data.ingredients) _IngredientTile(preference: p),
                ],
                if (data.recipes.isNotEmpty) ...[
                  const _Header('REZEPTE'),
                  for (final p in data.recipes) _RecipeTile(preference: p),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text(
          'POLAWARE hat noch nichts Verlässliches gelernt. Je öfter du bestätigst, '
          'tauschst oder neu vorschlagen lässt, desto besser werden die Vorschläge.',
          key: const Key('preferences-empty'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(
          text,
          style: Theme.of(context)
              .textTheme
              .labelMedium
              ?.copyWith(color: AppColors.textMuted, letterSpacing: 0.8),
        ),
      );
}

String _stateLabel(LearnedPreference p) => switch (p.state) {
      'liked' => 'Du magst das (von dir gesagt)',
      'disliked' => 'Du magst das nicht (von dir gesagt)',
      'leaning_liked' => 'Eher beliebt (aus deinen Handlungen abgeleitet)',
      _ => 'Eher unbeliebt (aus deinen Handlungen abgeleitet)',
    };

class _IngredientTile extends ConsumerWidget {
  const _IngredientTile({required this.preference});

  final LearnedPreference preference;

  Future<void> _correct(BuildContext context, WidgetRef ref, IngredientStance stance) async {
    try {
      await ref
          .read(learnedPreferencesProvider.notifier)
          .correct(preference.subjectKey, stance);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is ApiException ? e.message : 'Die Korrektur hat nicht geklappt.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final positive = preference.isPositive;
    return Card(
      key: Key('preference-${preference.subjectKey}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  positive ? Icons.thumb_up_alt_outlined : Icons.thumb_down_alt_outlined,
                  size: 18,
                  color: positive ? AppColors.success : AppColors.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    preference.displayName,
                    style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _stateLabel(preference),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: Key('preference-like-${preference.subjectKey}'),
                  onPressed: () => _correct(context, ref, IngredientStance.like),
                  child: const Text('Mag ich'),
                ),
                OutlinedButton(
                  key: Key('preference-dislike-${preference.subjectKey}'),
                  onPressed: () => _correct(context, ref, IngredientStance.dislike),
                  child: const Text('Mag ich nicht'),
                ),
                OutlinedButton(
                  key: Key('preference-neutral-${preference.subjectKey}'),
                  onPressed: () => _correct(context, ref, IngredientStance.neutral),
                  child: const Text('Egal'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RecipeTile extends StatelessWidget {
  const _RecipeTile({required this.preference});

  final LearnedPreference preference;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key('preference-recipe-${preference.subjectKey}'),
      child: ListTile(
        leading: Icon(
          preference.isPositive ? Icons.thumb_up_alt_outlined : Icons.thumb_down_alt_outlined,
          color: preference.isPositive ? AppColors.success : AppColors.warning,
        ),
        title: Text(preference.displayName),
        subtitle: Text(
          _stateLabel(preference),
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      ),
    );
  }
}

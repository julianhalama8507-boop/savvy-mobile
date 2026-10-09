import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/nested_navigation.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../auth/state/session_controller.dart';
import '../dev/dev_settings_screen.dart';
import '../finance/data/finance_repository.dart';
import '../finance/state/finance_controller.dart';
import '../household/household_screen.dart';
import '../meals/northstar/data/northstar_meal_repository.dart';
import '../meals/northstar/models/northstar_meal_models.dart';
import '../profile/profile_screen.dart';
import '../profile/state/profile_controller.dart';
import '../profile/widgets/recalculation_sheet.dart';
import 'preferences/preferences_screen.dart';

/// Settings (Northstar contract §11): Account · Household · Nutrition ·
/// Budget · Meal Prep · Preferences · Repair. A separate route reached from
/// the Dashboard header - never a fourth world and never a dead control: every
/// row below leads somewhere real or changes a real setting.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const _SectionLabel('KONTO'),
            const _AccountSection(),
            const _SectionLabel('HAUSHALT'),
            const _HouseholdSection(),
            const _SectionLabel('ERNÄHRUNG'),
            const _NutritionSection(),
            const _SectionLabel('BUDGET'),
            const _BudgetSection(),
            const _SectionLabel('MEAL PREP'),
            const _MealPrepSection(),
            const _SectionLabel('PRÄFERENZEN'),
            const _PreferencesSection(),
            const _SectionLabel('REPARATUR'),
            const _RepairSection(),
            // Debug builds only (compile-time constant, tree-shaken from
            // release): the dev Test-Reset that used to sit in Finance's
            // AppBar.
            if (kDebugMode) ...[
              const _SectionLabel('ENTWICKLUNG'),
              _NavTile(
                keyValue: 'settings-dev-reset',
                icon: Icons.science_outlined,
                title: 'Test-Reset (nur Debug)',
                subtitle: 'Nur in Debug-Builds sichtbar',
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DevSettingsScreen(),
                      ),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: AppColors.textMuted,
        letterSpacing: 0.8,
      ),
    ),
  );
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.keyValue,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String keyValue;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      key: Key(keyValue),
      leading: Icon(icon, color: AppColors.primaryAccent),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}

class _AccountSection extends ConsumerWidget {
  const _AccountSection();

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Abmelden?'),
            content: const Text('Du wirst von diesem Gerät abgemeldet.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Abbrechen'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Abmelden'),
              ),
            ],
          ),
    );
    if (confirmed != true) return;
    await ref.read(sessionControllerProvider.notifier).logout();
    if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        _NavTile(
          keyValue: 'settings-account',
          icon: Icons.person_rounded,
          title: 'Konto & Profil',
          subtitle: 'Name, Körperdaten, Ernährungsform, Verfügbarkeit',
          onTap:
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ProfileScreen()),
              ),
        ),
        _NavTile(
          keyValue: 'settings-logout',
          icon: Icons.logout_rounded,
          title: 'Abmelden',
          subtitle: 'Beendet die Sitzung auf diesem Gerät',
          onTap: () => _logout(context, ref),
        ),
      ],
    );
  }
}

class _HouseholdSection extends StatelessWidget {
  const _HouseholdSection();

  @override
  Widget build(BuildContext context) => _NavTile(
    keyValue: 'settings-household',
    icon: Icons.groups_rounded,
    title: 'Haushalt / WG',
    subtitle: 'Mitglieder einladen, beitreten, verwalten',
    onTap:
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const HouseholdScreen()),
        ),
  );
}

class _NutritionSection extends ConsumerWidget {
  const _NutritionSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final profile = ref.watch(profileControllerProvider);
    return Card(
      key: const Key('settings-nutrition'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: profile.when(
          loading: () => const LinearProgressIndicator(),
          error:
              (_, _) => Text(
                'Dein Ernährungsziel konnte nicht geladen werden.',
                style: theme.textTheme.bodyMedium,
              ),
          data: (state) {
            final baseline = state.nutritionBaseline;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (baseline == null)
                  Text(
                    'Noch kein Ernährungsziel bestätigt.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  )
                else ...[
                  Text(
                    '${baseline.dailyCalories} kcal/Tag',
                    key: const Key('settings-nutrition-kcal'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Protein ${baseline.proteinG} g · Kohlenhydrate ${baseline.carbsG} g · '
                    'Fett ${baseline.fatG} g',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    baseline.source == 'manual_override'
                        ? 'Manuell angepasst – keine medizinische Empfehlung.'
                        : 'Berechnet aus deinen Körperdaten.',
                    key: const Key('settings-nutrition-source'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color:
                          baseline.source == 'manual_override'
                              ? AppColors.warning
                              : AppColors.textMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.tonal(
                  key: const Key('settings-nutrition-edit'),
                  onPressed:
                      state.bodyProfile == null
                          ? null
                          : () => showRecalculationSheet(context, baseline),
                  child: Text(
                    baseline == null
                        ? 'Ziel berechnen'
                        : 'Ziel neu berechnen oder anpassen',
                  ),
                ),
                if (state.bodyProfile == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Körperdaten werden benötigt, um ein Ziel zu berechnen.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Owns its [TextEditingController] so it is disposed with the dialog route,
/// not while the closing animation is still building the field.
class _BudgetDialog extends StatefulWidget {
  const _BudgetDialog({required this.initial});

  final double initial;

  @override
  State<_BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<_BudgetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial.toStringAsFixed(0),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Monatsbudget'),
    content: TextField(
      key: const Key('settings-budget-field'),
      controller: _controller,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(suffixText: '€'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        key: const Key('settings-budget-save'),
        onPressed: () {
          final parsed = double.tryParse(
            _controller.text.trim().replaceAll(',', '.'),
          );
          if (parsed != null && parsed > 0) Navigator.of(context).pop(parsed);
        },
        child: const Text('Speichern'),
      ),
    ],
  );
}

class _BudgetSection extends ConsumerWidget {
  const _BudgetSection();

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    double current,
  ) async {
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _BudgetDialog(initial: current),
    );
    if (value == null || !context.mounted) return;
    try {
      await ref
          .read(financeRepositoryProvider)
          .updateBudget(ref.read(activeWorkspaceIdProvider), value);
      await ref.read(financeControllerProvider.notifier).refresh();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is ApiException
                ? e.message
                : 'Budget konnte nicht gespeichert werden.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final finance = ref.watch(financeControllerProvider);
    return Card(
      key: const Key('settings-budget'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: finance.when(
          loading: () => const LinearProgressIndicator(),
          error:
              (_, _) => Text(
                'Dein Budget konnte nicht geladen werden.',
                style: theme.textTheme.bodyMedium,
              ),
          data:
              (overview) => Row(
                children: [
                  Expanded(
                    child: Text(
                      '${overview.status.budget.toStringAsFixed(2).replaceAll('.', ',')} € pro Monat',
                      key: const Key('settings-budget-value'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('settings-budget-edit'),
                    onPressed:
                        () => _edit(context, ref, overview.status.budget),
                    child: const Text('Ändern'),
                  ),
                ],
              ),
        ),
      ),
    );
  }
}

final mealPrepSettingsProvider = AsyncNotifierProvider.autoDispose<
  MealPrepSettingsController,
  MealPrepSettings
>(MealPrepSettingsController.new);

class MealPrepSettingsController
    extends AutoDisposeAsyncNotifier<MealPrepSettings> {
  @override
  Future<MealPrepSettings> build() =>
      ref.watch(northstarMealRepositoryProvider).fetchMealPrep();

  Future<void> save({required bool enabled, required int days}) async {
    final saved = await ref
        .read(northstarMealRepositoryProvider)
        .saveMealPrep(enabled: enabled, lunchFollowUpDays: days);
    state = AsyncData(saved);
  }
}

class _MealPrepSection extends ConsumerWidget {
  const _MealPrepSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(mealPrepSettingsProvider);
    final controller = ref.read(mealPrepSettingsProvider.notifier);

    Future<void> save(bool enabled, int days) async {
      try {
        await controller.save(enabled: enabled, days: days);
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException
                  ? e.message
                  : 'Meal Prep konnte nicht gespeichert werden.',
            ),
          ),
        );
      }
    }

    return Card(
      key: const Key('settings-meal-prep'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: settings.when(
          loading: () => const LinearProgressIndicator(),
          error:
              (_, _) => Text(
                'Meal Prep konnte nicht geladen werden.',
                style: theme.textTheme.bodyMedium,
              ),
          data:
              (s) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    key: const Key('settings-meal-prep-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mittagessen vorkochen'),
                    subtitle: const Text(
                      'Einmal kochen, mehrere Mittage essen',
                    ),
                    value: s.enabled,
                    onChanged:
                        (on) => save(
                          on,
                          on
                              ? (s.lunchFollowUpDays == 0
                                  ? 1
                                  : s.lunchFollowUpDays)
                              : 0,
                        ),
                  ),
                  if (s.enabled) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Zusätzliche Mittage nach dem Kochtag:',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var d = 1; d <= s.maxFollowUpDays; d++)
                          ChoiceChip(
                            key: Key('settings-meal-prep-days-$d'),
                            label: Text(d == 1 ? '1 Tag' : '$d Tage'),
                            selected: s.lunchFollowUpDays == d,
                            onSelected: (_) => save(true, d),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Insgesamt höchstens ${s.maxFollowUpDays + 1} Portionen aus einem Kochen. '
                      'Gilt für neu geplante Mittagessen.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    s.notice,
                    key: const Key('settings-meal-prep-notice'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
        ),
      ),
    );
  }
}

class _PreferencesSection extends StatelessWidget {
  const _PreferencesSection();

  @override
  Widget build(BuildContext context) => _NavTile(
    keyValue: 'settings-preferences',
    icon: Icons.favorite_border_rounded,
    title: 'Was POLAWARE über dich gelernt hat',
    subtitle: 'Vorlieben ansehen und korrigieren',
    onTap:
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const PreferencesScreen()),
        ),
  );
}

class _RepairSection extends StatelessWidget {
  const _RepairSection();

  @override
  Widget build(BuildContext context) => _NavTile(
    keyValue: 'settings-repair',
    icon: Icons.build_circle_outlined,
    title: 'Vorrat prüfen & korrigieren',
    subtitle: 'Wenn die Automatik falsch lag: Bestand ansehen und berichtigen',
    onTap: () => openKitchenScreen<void>(context),
  );
}

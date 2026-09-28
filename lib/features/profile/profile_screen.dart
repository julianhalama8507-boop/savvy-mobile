import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../auth/state/session_controller.dart';
import '../availability/widgets/availability_profile_section.dart';
import 'data/profile_repository.dart';
import 'models/profile_models.dart';
import 'state/profile_controller.dart';
import 'widgets/body_profile_edit_sheet.dart';
import 'widgets/dietary_profile_edit_sheet.dart';
import 'widgets/display_name_edit_dialog.dart';
import 'widgets/recalculation_sheet.dart';

/// Profile (SPEC-015A) — account configuration, not a sixth bottom-nav
/// world. Reachable only from the Finance AppBar's admin actions, same
/// pattern as [HouseholdScreen]. Personal and user-global: nothing here
/// reads or writes `activeWorkspaceIdProvider`.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: SafeArea(
        child: AsyncView<ProfileState>(
          value: profile,
          onRetry: () => ref.read(profileControllerProvider.notifier).refresh(),
          builder: (context, state) => RefreshIndicator(
            color: AppColors.primaryAccent,
            backgroundColor: AppColors.surfaceElevated,
            onRefresh: () => ref.read(profileControllerProvider.notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                _HeaderSection(state: state),
                const SizedBox(height: 20),
                _SectionLabel('KÖRPER'),
                const SizedBox(height: 10),
                _BodySection(state: state),
                const SizedBox(height: 20),
                _SectionLabel('ERNÄHRUNGSZIEL'),
                const SizedBox(height: 10),
                _NutritionGoalSection(state: state),
                const SizedBox(height: 20),
                _SectionLabel('ERNÄHRUNGSPRÄFERENZEN'),
                const SizedBox(height: 10),
                _DietarySection(state: state),
                const SizedBox(height: 20),
                _SectionLabel('VERFÜGBARKEIT'),
                const SizedBox(height: 10),
                const AvailabilityProfileSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text, style: Theme.of(context).textTheme.labelMedium);
  }
}

void _showError(BuildContext context, Object error) {
  final message = error is ApiException ? error.message : 'Aktion fehlgeschlagen.';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class _HeaderSection extends ConsumerWidget {
  const _HeaderSection({required this.state});

  final ProfileState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            CircleAvatar(
              radius: 26,
              backgroundColor: AppColors.surfaceElevated,
              child: Text(
                state.user.displayName.isEmpty ? '?' : state.user.displayName[0].toUpperCase(),
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(state.user.displayName,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(state.user.email,
                      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Name ändern',
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => _editDisplayName(context, ref),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editDisplayName(BuildContext context, WidgetRef ref) async {
    final newName = await showDisplayNameEditDialog(context, state.user.displayName);
    if (newName == null || newName.isEmpty || !context.mounted) return;
    try {
      await ref.read(profileRepositoryProvider).updateDisplayName(newName);
      // The backend response is canonical; refresh both Profile and the
      // session so every reader of the current user's name (not just this
      // screen) picks up the rename without a logout/login.
      await Future.wait([
        ref.read(profileControllerProvider.notifier).refresh(),
        ref.read(sessionControllerProvider.notifier).refreshCurrentUser(),
      ]);
    } catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }
}

class _BodySection extends ConsumerWidget {
  const _BodySection({required this.state});

  final ProfileState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final body = state.bodyProfile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (body == null)
              Text(
                'Noch keine Körperdaten hinterlegt.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              )
            else ...[
              Row(
                children: [
                  Expanded(child: _StatTile(label: 'Alter', value: '${body.age} Jahre')),
                  Expanded(
                      child: _StatTile(
                          label: 'Größe', value: '${body.heightCm.toStringAsFixed(0)} cm')),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: _StatTile(
                          label: 'Gewicht', value: '${body.weightKg.toStringAsFixed(1)} kg')),
                  Expanded(
                    child: _StatTile(
                      label: 'Aktivität',
                      value: body.activityLevel?.label ?? 'Unbekannt',
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _edit(context, ref),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: Text(body == null ? 'Angeben' : 'Bearbeiten'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final draft = await showBodyProfileEditSheet(context, state.bodyProfile);
    if (draft == null || !context.mounted) return;
    try {
      await ref.read(profileRepositoryProvider).putBodyProfile(
            age: draft.age,
            heightCm: draft.heightCm,
            weightKg: draft.weightKg,
            activityLevel: draft.activityLevel,
            calculationSex: draft.calculationSex,
          );
      // Deliberately does NOT touch the nutrition baseline — an existing
      // confirmed target stays untouched until the user explicitly
      // recalculates. Refreshing Profile alone makes the "stale" hint
      // (derived from body.updatedAt vs baseline.confirmedAt) appear if
      // relevant.
      await ref.read(profileControllerProvider.notifier).refresh();
    } catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _NutritionGoalSection extends ConsumerWidget {
  const _NutritionGoalSection({required this.state});

  final ProfileState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final baseline = state.nutritionBaseline;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (baseline == null)
              Text(
                'Noch kein Ernährungsziel bestätigt.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              )
            else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('${baseline.dailyCalories} kcal/Tag',
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  _SourceBadge(baseline: baseline),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Protein ${baseline.proteinG} g · Kohlenhydrate ${baseline.carbsG} g · '
                'Fett ${baseline.fatG} g',
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
              ),
              if (baseline.goalType != null) ...[
                const SizedBox(height: 4),
                Text(baseline.goalType!.label,
                    style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
              ],
              if (state.isBaselineStale) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Körperdaten geändert — Empfehlung aktualisieren.',
                    style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: state.bodyProfile == null
                    ? null
                    : () => showRecalculationSheet(context, baseline),
                child: const Text('Ziel neu berechnen'),
              ),
            ),
            if (state.bodyProfile == null) ...[
              const SizedBox(height: 6),
              Text(
                'Körperdaten werden benötigt, um ein Ziel zu berechnen.',
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.baseline});

  final NutritionBaseline baseline;

  @override
  Widget build(BuildContext context) {
    final label = baseline.isCalculated ? 'Von POLAWARE berechnet' : 'Manuell angepasst';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.textMuted),
      ),
    );
  }
}

class _DietarySection extends ConsumerWidget {
  const _DietarySection({required this.state});

  final ProfileState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dietary = state.dietaryProfile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (dietary == null)
              Text(
                'Noch keine Ernährungsweise hinterlegt.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              )
            else ...[
              Text(dietary.dietaryPreference?.label ?? 'Unbekannt',
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (dietary.restrictions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final restriction in dietary.restrictions) Chip(label: Text(restriction)),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _edit(context, ref),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: Text(dietary == null ? 'Angeben' : 'Bearbeiten'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final draft = await showDietaryProfileEditSheet(context, state.dietaryProfile);
    if (draft == null || !context.mounted) return;
    try {
      await ref.read(profileRepositoryProvider).putDietaryProfile(
            dietaryPreference: draft.dietaryPreference,
            restrictions: draft.restrictions,
          );
      // No downstream consumer currently reads dietary preference, so only
      // Profile itself needs to refresh — no domain-wide sync.
      await ref.read(profileControllerProvider.notifier).refresh();
    } catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }
}

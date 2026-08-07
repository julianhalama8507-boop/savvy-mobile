import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import 'models/household_models.dart';
import 'state/household_controller.dart';

/// Haushalt / WG (SPEC-005, Goal 1).
///
/// The missing piece the whole WG feature set was blocked on: a place to
/// actually *create* the household. Before this screen, `roommates` rows
/// could only come into existence as a side effect of booking a ledger
/// transaction — so there was never anybody for a fridge item to belong to.
///
/// Reachable from the Finance tab (the WG ledger lives there).
class HouseholdScreen extends ConsumerWidget {
  const HouseholdScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final household = ref.watch(householdControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Haushalt')),
      body: SafeArea(
        child: AsyncView<Household>(
          value: household,
          onRetry: () =>
              ref.read(householdControllerProvider.notifier).refresh(),
          builder: (context, data) => RefreshIndicator(
            color: AppColors.primaryAccent,
            backgroundColor: AppColors.surfaceElevated,
            onRefresh: () =>
                ref.read(householdControllerProvider.notifier).refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                _ModeCard(household: data),
                const SizedBox(height: 20),
                Text('MITGLIEDER (${data.activeMembers.length})',
                    style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 10),
                for (final member in data.members) ...[
                  _MemberTile(
                    member: member,
                    onRename: (name) =>
                        _run(context, ref, () => ref
                            .read(householdControllerProvider.notifier)
                            .renameMember(member.id, name)),
                    onToggleActive: (active) =>
                        _run(context, ref, () => ref
                            .read(householdControllerProvider.notifier)
                            .setMemberActive(member.id, active)),
                  ),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _addMember(context, ref),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Mitbewohner:in hinzufügen'),
                ),
                const SizedBox(height: 16),
                Text(
                  'Sobald ihr zu zweit seid, wechselt Savvy automatisch in '
                  'den WG-Modus: Kühlschrank-Artikel und Einkaufsliste '
                  'bekommen dann eine Besitzangabe („Ich“, „Haushalt“ oder '
                  'eine Person).',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addMember(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mitbewohner:in hinzufügen'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Hinzufügen'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    await _run(context, ref,
        () => ref.read(householdControllerProvider.notifier).addMember(name));
  }

  /// Runs a mutation and turns any [ApiException] into a snackbar.
  ///
  /// The backend refuses to deactivate a member with an open balance (422);
  /// its message explains why, so it is shown verbatim rather than replaced
  /// with a generic failure string.
  static Future<void> _run(BuildContext context, WidgetRef ref,
      Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!context.mounted) return;
      final message =
          e is ApiException ? e.message : 'Aktion fehlgeschlagen.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class _ModeCard extends ConsumerWidget {
  const _ModeCard({required this.household});

  final Household household;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('MODUS', style: theme.textTheme.labelMedium),
            const SizedBox(height: 10),
            SegmentedButton<HouseholdMode>(
              segments: HouseholdMode.values
                  .map((m) => ButtonSegment<HouseholdMode>(
                        value: m,
                        label: Text(m.label, textAlign: TextAlign.center),
                      ))
                  .toList(),
              selected: {household.mode},
              onSelectionChanged: (selection) => HouseholdScreen._run(
                context,
                ref,
                () => ref
                    .read(householdControllerProvider.notifier)
                    .setMode(selection.first),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              household.isShared
                  ? 'Artikel können einer Person oder dem Haushalt gehören.'
                  : 'Alles gehört dir — die Besitz-Anzeige bleibt ausgeblendet.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.onRename,
    required this.onToggleActive,
  });

  final HouseholdMember member;
  final ValueChanged<String> onRename;
  final ValueChanged<bool> onToggleActive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final owed = member.balance > 0.005;
    final owes = member.balance < -0.005;

    return Card(
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: CircleAvatar(
          backgroundColor: AppColors.surfaceElevated,
          child: Text(
            member.name.isEmpty ? '?' : member.name.characters.first,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                member.name,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (member.isMe) ...[
              const SizedBox(width: 8),
              const _Chip(label: 'DU', color: AppColors.primaryAccent),
            ],
            if (!member.isActive) ...[
              const SizedBox(width: 8),
              const _Chip(label: 'INAKTIV', color: AppColors.textMuted),
            ],
          ],
        ),
        subtitle: Text(
          owed
              ? 'bekommt ${member.balance.toStringAsFixed(2)} €'
              : owes
                  ? 'schuldet ${(-member.balance).toStringAsFixed(2)} €'
                  : 'ausgeglichen',
          style: theme.textTheme.bodySmall?.copyWith(
            color: owed
                ? AppColors.success
                : owes
                    ? AppColors.warning
                    : AppColors.textMuted,
          ),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) async {
            if (value == 'rename') {
              final name = await _promptName(context, member.name);
              if (name != null && name.isNotEmpty) onRename(name);
            } else {
              onToggleActive(!member.isActive);
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'rename', child: Text('Umbenennen')),
            PopupMenuItem(
              value: 'toggle',
              child: Text(member.isActive ? 'Deaktivieren' : 'Reaktivieren'),
            ),
          ],
        ),
      ),
    );
  }

  static Future<String?> _promptName(BuildContext context, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Umbenennen'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/observability/analytics.dart';
import '../../core/observability/analytics_events.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../auth/state/session_controller.dart';
import 'data/household_repository.dart';
import 'models/household_models.dart';
import 'state/household_controller.dart';
import 'state/invitation_controller.dart';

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
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _invitePerson(context, ref),
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('Person per Einladung hinzufügen'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _joinHousehold(context, ref),
                  icon: const Icon(Icons.group_add_rounded),
                  label: const Text('Einladungscode einlösen'),
                ),
                const SizedBox(height: 16),
                Text(
                  'Sobald ihr zu zweit seid, wechselt POLAWARE automatisch in '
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

  /// SPEC-014A: creates a 7-day invitation and shows it once — the raw
  /// token never appears anywhere else in the app after this dialog closes.
  Future<void> _invitePerson(BuildContext context, WidgetRef ref) async {
    // SPEC-028: fired at the deterministic start of the invite-creation
    // flow — before the network call, so it reflects the user's action
    // regardless of whether creation itself succeeds.
    analytics.capture(const InviteStarted());
    InvitationCreateResult invitation;
    try {
      invitation =
          await ref.read(invitationsControllerProvider.notifier).createInvitation();
    } catch (e) {
      // SPEC-028: invite creation is a deliberate, meaningful user action.
      final event = RecoverableErrorEvent.forFlow(RecoverableErrorFlow.household, e);
      if (event != null) analytics.capture(event);
      if (!context.mounted) return;
      final message = e is ApiException ? e.message : 'Einladung fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _InvitationCreatedDialog(invitation: invitation),
    );
  }

  /// SPEC-014A: manual invite-code entry -> preview -> explicit confirm ->
  /// accept -> select the joined workspace.
  ///
  /// No deep-link infrastructure exists in this app yet, so this is
  /// deliberately code-entry only (per the SPEC-014A scope decision) —
  /// nothing here duplicates the backend's own validation, it only calls
  /// preview/accept and renders whatever the backend truthfully reports.
  ///
  /// Deliberately two separate phases, not one try/catch:
  ///
  ///  1. Acceptance itself — handled entirely inside [_JoinHouseholdDialog]
  ///     (its own try/catch maps invite-specific errors: expired/revoked/
  ///     already-used/not-found). The dialog only ever pops a non-null
  ///     [InvitationAcceptResult] once `POST /household/invitations/accept`
  ///     has actually succeeded server-side.
  ///  2. Selecting the now-joined workspace via
  ///     [SessionController.refreshWorkspacesAndSelect] — a *second*,
  ///     independent network call. If phase 2 fails, the membership from
  ///     phase 1 already exists; this must never be reported as a failed
  ///     join, and must never trigger a second accept (the token is
  ///     single-use and would just 409). No `ref.watch(activeWorkspaceIdProvider)`
  ///     dependent controller can rebuild until the workspace is actually
  ///     selected, so every workspace-scoped screen simply keeps showing
  ///     the previous workspace's data until the user reloads — truthful,
  ///     not silently wrong.
  Future<void> _joinHousehold(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<InvitationAcceptResult>(
      context: context,
      builder: (context) => const _JoinHouseholdDialog(),
    );
    if (result == null || !context.mounted) return;

    // Phase 2: select the joined workspace. Every workspace-scoped
    // controller (Today/Inventory/Shopping/Finance/Household, ...) now
    // watches `activeWorkspaceIdProvider` in its own `build()`, so this one
    // state change is enough to make the whole app rebuild against the new
    // workspace — no manual per-domain refresh needed here.
    try {
      await ref
          .read(sessionControllerProvider.notifier)
          .refreshWorkspacesAndSelect(result.workspaceId);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Beigetreten, aber die Ansicht konnte nicht aktualisiert werden. '
            'Bitte neu laden.',
          ),
        ),
      );
      return;
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${result.workspaceName} beigetreten.')),
    );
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

/// SPEC-014A: shown exactly once, right after `POST
/// /household/{workspace_id}/invitations` — the only place the raw
/// invitation token is ever displayed.
class _InvitationCreatedDialog extends StatelessWidget {
  const _InvitationCreatedDialog({required this.invitation});

  final InvitationCreateResult invitation;

  @override
  Widget build(BuildContext context) {
    final days = invitation.expiresAt.difference(DateTime.now()).inDays;
    return AlertDialog(
      title: const Text('Einladung erstellt'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Teile diesen Code — er läuft in 7 Tagen ab und ist nur einmal gültig.'),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              invitation.token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            days >= 1 ? 'Gültig noch $days Tage.' : 'Läuft heute ab.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: invitation.token));
            // SPEC-028: copying the code IS the one user-visible invite
            // action this dialog offers — the deterministic "completed"
            // boundary (see analytics_events.dart). Never carries the
            // token itself.
            analytics.capture(const InviteCompleted());
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Code kopiert.')));
            }
          },
          child: const Text('Kopieren'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fertig'),
        ),
      ],
    );
  }
}

/// SPEC-014A: manual invite-code entry with an explicit preview-then-accept
/// step. Pops the [InvitationAcceptResult] on a successful accept, or
/// `null` if cancelled at any point.
class _JoinHouseholdDialog extends ConsumerStatefulWidget {
  const _JoinHouseholdDialog();

  @override
  ConsumerState<_JoinHouseholdDialog> createState() => _JoinHouseholdDialogState();
}

class _JoinHouseholdDialogState extends ConsumerState<_JoinHouseholdDialog> {
  final _controller = TextEditingController();
  InvitationPreview? _preview;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadPreview() async {
    final token = _controller.text.trim();
    if (token.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final preview =
          await ref.read(householdRepositoryProvider).previewInvitation(token);
      setState(() => _preview = preview);
    } catch (e) {
      setState(() => _error = _mapError(e));
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _accept() async {
    final token = _controller.text.trim();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(householdRepositoryProvider).acceptInvitation(token);
      // SPEC-028: fired only now — the backend membership fact above has
      // already been created. Never carries the token, workspace id, or
      // any name.
      analytics.capture(const WorkspaceJoined());
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      // SPEC-028: accepting an invite is a deliberate, meaningful user
      // action — an expired/already-used/not-found token (404/409/410)
      // is never emitted (see RecoverableErrorEvent.forFlow), only a
      // genuine infrastructure failure is.
      final event = RecoverableErrorEvent.forFlow(RecoverableErrorFlow.household, e);
      if (event != null) analytics.capture(event);
      setState(() {
        _error = _mapError(e);
        _preview = null; // Force re-entry — the token's state has moved on.
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _mapError(Object e) {
    if (e is! ApiException) return 'Beitritt fehlgeschlagen.';
    return switch (e.statusCode) {
      404 => 'Einladung nicht gefunden oder ungültig.',
      410 => e.message, // "abgelaufen" / "widerrufen" — backend text is exact.
      409 => e.message, // "bereits verwendet" / already a member.
      _ => e.message,
    };
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return AlertDialog(
      title: const Text('Einladungscode einlösen'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (preview == null) ...[
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Einladungscode einfügen'),
              onSubmitted: (_) => _loadPreview(),
            ),
          ] else ...[
            Text('Haushalt: ${preview.workspaceName}',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text('Möchtest du diesem Haushalt beitreten?'),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AppColors.warning)),
          ],
          if (_loading) ...[
            const SizedBox(height: 10),
            const Center(child: CircularProgressIndicator()),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        if (preview == null)
          FilledButton(
            onPressed: _loading ? null : _loadPreview,
            child: const Text('Vorschau'),
          )
        else
          FilledButton(
            onPressed: _loading ? null : _accept,
            child: const Text('Beitreten'),
          ),
      ],
    );
  }
}

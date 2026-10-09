import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/async_view.dart';
import '../models/availability_models.dart';
import '../state/availability_controller.dart';

/// SPEC-029A: Profile's "Availability" section — the ONLY UI surface for
/// connecting/disconnecting device-calendar availability. Never shows an
/// event title, location, count, or any other calendar content — only
/// this app's OWN connect/permission state (see the architecture freeze's
/// "PERMISSION UX" section).
class AvailabilityProfileSection extends ConsumerWidget {
  const AvailabilityProfileSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final availability = ref.watch(availabilityControllerProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: AsyncView<AvailabilityUiState>(
          value: availability,
          onRetry: () => ref.read(availabilityControllerProvider.notifier).refreshStatus(),
          builder: (context, state) => _AvailabilityBody(state: state),
        ),
      ),
    );
  }
}

class _AvailabilityBody extends ConsumerWidget {
  const _AvailabilityBody({required this.state});

  final AvailabilityUiState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final (title, subtitle) = _statusText(state);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(_statusIcon(state), size: 20, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _actionsFor(context, ref, state),
        ),
      ],
    );
  }

  static (String, String) _statusText(AvailabilityUiState state) {
    if (kIsWeb) {
      return (
        'Nur in der App verfügbar',
        'Die Kalender-Verfügbarkeit liest den Kalender deines Geräts und ist '
            'deshalb nur in der POLAWARE-App für iOS und Android verfügbar — '
            'im Web gibt es dafür keinen Gerätekalender-Zugriff.',
      );
    }
    if (!state.enabled) {
      return (
        'Nicht verbunden',
        'POLAWARE kann deinen Gerätekalender nutzen, um zu erkennen, ob gerade '
            'ein ungünstiger Moment für eine Empfehlung ist. Kalenderinhalte '
            'bleiben dabei immer auf deinem Gerät — POLAWARE zeigt niemals '
            'Termintitel oder Details an.',
      );
    }
    return switch (state.permission) {
      AvailabilityPermissionState.granted => (
          'Verbunden',
          'POLAWARE erkennt, ob gerade ein ungünstiger Moment ist — ohne '
              'Termininhalte zu lesen oder anzuzeigen.',
        ),
      AvailabilityPermissionState.denied => (
          'Zugriff verweigert',
          'POLAWARE hat aktuell keinen Kalenderzugriff. Du kannst ihn in den '
              'Geräte-Einstellungen erneut erlauben.',
        ),
      AvailabilityPermissionState.restricted => (
          'Zugriff eingeschränkt',
          'Der Kalenderzugriff ist auf diesem Gerät eingeschränkt (z. B. durch '
              'Kindersicherung oder eine Geräteverwaltung).',
        ),
      AvailabilityPermissionState.unavailable => (
          'Kalenderzugriff nicht verfügbar',
          'Der Kalenderzugriff konnte nicht geprüft werden. Bestehende '
              'Funktionen sind davon nicht betroffen.',
        ),
      AvailabilityPermissionState.notDetermined => (
          'Verbindung ausstehend',
          'Die Kalender-Berechtigung wurde noch nicht erteilt.',
        ),
    };
  }

  static IconData _statusIcon(AvailabilityUiState state) {
    if (kIsWeb) return Icons.phone_iphone_rounded;
    if (!state.enabled) return Icons.event_note_outlined;
    return switch (state.permission) {
      AvailabilityPermissionState.granted => Icons.event_available_rounded,
      AvailabilityPermissionState.denied => Icons.event_busy_rounded,
      AvailabilityPermissionState.restricted => Icons.lock_outline_rounded,
      AvailabilityPermissionState.unavailable => Icons.error_outline_rounded,
      AvailabilityPermissionState.notDetermined => Icons.event_note_outlined,
    };
  }

  List<Widget> _actionsFor(BuildContext context, WidgetRef ref, AvailabilityUiState state) {
    // No device calendar exists to connect to in a browser — never offer a
    // button that can only ever fail (see `_statusText`'s web branch).
    if (kIsWeb) return const [];
    if (!state.enabled) {
      return [
        FilledButton.tonal(
          onPressed: () => _showExplanationThenConnect(context, ref),
          child: const Text('Kalender verbinden'),
        ),
      ];
    }

    final actions = <Widget>[];
    if (state.permission == AvailabilityPermissionState.denied) {
      actions.add(
        OutlinedButton(
          onPressed: () => ref.read(availabilityControllerProvider.notifier).openSettings(),
          child: const Text('In Einstellungen öffnen'),
        ),
      );
    }
    if (state.permission == AvailabilityPermissionState.notDetermined) {
      actions.add(
        FilledButton.tonal(
          onPressed: () => _showExplanationThenConnect(context, ref),
          child: const Text('Verbinden'),
        ),
      );
    }
    actions.add(
      OutlinedButton(
        onPressed: () => ref.read(availabilityControllerProvider.notifier).disconnect(),
        child: const Text('Trennen'),
      ),
    );
    return actions;
  }

  /// Required flow per the architecture freeze: value explanation FIRST,
  /// then (only on explicit confirm) the OS permission dialog. iOS is
  /// called out by name in the copy since Apple's own dialog will say
  /// "Full Access" (there is no OS-level read-only tier there) — POLAWARE
  /// itself still only ever reads and never writes.
  static Future<void> _showExplanationThenConnect(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Kalender verbinden'),
        content: const Text(
          'POLAWARE nutzt deinen Gerätekalender nur, um zu erkennen, ob gerade '
          'ein ungünstiger Moment ist — Kalenderinhalte bleiben auf deinem '
          'Gerät. POLAWARE zeigt niemals Termintitel, Orte oder Teilnehmer an '
          'und ändert nie etwas in deinem Kalender.\n\n'
          'Auf iOS zeigt das System dabei möglicherweise "Vollzugriff" an, da '
          'Apple keine reine Lesezugriff-Stufe anbietet — POLAWARE selbst '
          'liest ausschließlich und schreibt nie.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Verstanden, verbinden'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(availabilityControllerProvider.notifier).connect();
    }
  }
}

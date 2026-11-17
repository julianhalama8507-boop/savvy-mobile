import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../onboarding/state/onboarding_status_controller.dart';

/// Development settings — never linked from production UI (see the
/// `kDebugMode` guard around its entry point in [RootShell]).
///
/// Currently hosts the SPEC-004 "Test-Reset" action: calls
/// `POST /api/v1/dev/reset-state` and forces navigation back to the start
/// of the mandatory onboarding funnel.
class DevSettingsScreen extends ConsumerStatefulWidget {
  const DevSettingsScreen({super.key});

  @override
  ConsumerState<DevSettingsScreen> createState() => _DevSettingsScreenState();
}

class _DevSettingsScreenState extends ConsumerState<DevSettingsScreen> {
  bool _resetting = false;

  Future<void> _handleReset() async {
    setState(() => _resetting = true);
    try {
      await ref.read(onboardingStatusProvider.notifier).resetForDev();
      if (!mounted) return;
      // Pop back to the app root — AppGate re-reads the (now `false`)
      // status and re-mounts the Premium Onboarding flow from its first stage.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Reset fehlgeschlagen: ${e.message}')));
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Entwicklereinstellungen')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: AppColors.warning.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.science_outlined, color: AppColors.warning),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Nur für QA / Entwicklung sichtbar (kDebugMode).',
                    style: TextStyle(color: AppColors.warning),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.restart_alt_rounded, color: AppColors.error),
            title: const Text('Test-Reset'),
            subtitle: const Text(
              'Setzt den Workspace zurück und öffnet erneut den VVS-Diamant-Onboarding-Flow.',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _resetting ? null : _handleReset,
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            icon: _resetting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.restart_alt_rounded),
            label: Text(_resetting ? 'Wird zurückgesetzt …' : 'Onboarding zurücksetzen'),
          ),
        ],
      ),
    );
  }
}

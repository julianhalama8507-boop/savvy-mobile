import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/spacing.dart';
import '../../../core/theme/app_colors.dart';
import 'manual_log_sheet.dart';

/// SPEC-011B Phase 2 — the voice-audit UI boundary.
///
/// This is a boundary, not a feature: there is no audio-transcription
/// backend to call yet (no endpoint exists in `savvy/api/v1`), so this
/// widget never requests microphone permission and never records anything.
///
/// [VoiceStage] models the full state machine a real pipeline will need
/// (`listening` → `processing` → `result`/`error`) so a future phase can
/// slot the real implementation in without a UI rewrite — but Phase 2
/// deliberately never *enters* `listening` or `processing` with fake
/// content. Animating a waveform or a "listening…" spinner over a
/// microphone that isn't actually recording would misrepresent what the
/// app is doing, which the strict "never fake transcription" rule rules
/// out just as much as inventing a transcript would. The UI goes straight
/// from [VoiceStage.idle] to [VoiceStage.unavailable] and offers the real,
/// working manual-log path instead.
enum VoiceStage { idle, listening, processing, result, error, unavailable }

Future<void> showVoiceLogSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    // Content-sized rather than capped to a fraction of the screen height —
    // combined with the SingleChildScrollView below, this is what actually
    // prevents the RenderFlex overflow on short/landscape screens: without
    // it, the sheet is handed a fixed max height (~9/16 of the screen) that
    // this content can exceed with no way to scroll out of the overflow.
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _VoiceLogSheet(),
  );
}

class _VoiceLogSheet extends StatelessWidget {
  const _VoiceLogSheet();

  // Phase 2 has exactly one reachable stage: `unavailable`. See the class
  // doc above for why `listening`/`processing` are modeled but never shown.
  static const VoiceStage _stage = VoiceStage.unavailable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    assert(_stage == VoiceStage.unavailable);

    return AnimatedSwitcher(
      duration: Motion.standard,
      child: SafeArea(
        key: const ValueKey(_stage),
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: Icon(Icons.mic_off_rounded, color: AppColors.textMuted, size: 26),
              ),
              const SizedBox(height: Spacing.lg),
              Text('Sprach-Logging', style: theme.textTheme.titleLarge),
              const SizedBox(height: Spacing.xs),
              Text(
                'Noch nicht verfügbar',
                style: theme.textTheme.labelMedium?.copyWith(color: AppColors.warning),
              ),
              const SizedBox(height: Spacing.md),
              Text(
                'POLAWARE kann Mahlzeiten bald per Sprache erfassen. Diese Funktion '
                'ist noch nicht angebunden — es wird kein Ton aufgenommen und '
                'nichts wird erfunden. Bis dahin: manuell oder per Scan loggen.',
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: Spacing.xl),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    showManualLogSheet(context);
                  },
                  child: const Text('Manuell eingeben'),
                ),
              ),
              const SizedBox(height: Spacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Schließen'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/design/animation_system.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/theme/app_colors.dart';
import 'universal_command_sheet.dart';

/// The compact command pill docked above the world navigation — the app's
/// central voice/text controller. Presentational: it only opens the universal
/// command sheet.
///
/// Phase 6 polish: a clear mic focal point, a restrained accent ring and a
/// barely-there halo in the current world's colour, quiet elevation, the
/// shared [PressableScale] press feedback and one light haptic on a deliberate
/// tap. It never pulses and never pretends the microphone is listening — real
/// recording state lives in the sheet.
class UniversalCommandLauncher extends ConsumerWidget {
  const UniversalCommandLauncher({super.key});

  static const double _minHeight = 48;

  void _open(BuildContext context) {
    HapticFeedback.lightImpact();
    showUniversalCommandSheet(context);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(
      selectedTabProvider.select((tab) => SavvyWorld.forTab(tab).accent),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Center(
        child: Semantics(
          button: true,
          label: 'Befehl per Sprache oder Text',
          onTap: () => _open(context),
          excludeSemantics: true,
          child: PressableScale(
            key: const Key('universal-command-launcher'),
            pressedScale: 0.97,
            onTap: () => _open(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: _minHeight,
                maxWidth: 280,
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 6, 18, 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.5)),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.14),
                      blurRadius: 14,
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      key: const Key('universal-command-mic'),
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.18),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Icon(Icons.mic_rounded, color: accent, size: 20),
                    ),
                    const SizedBox(width: 10),
                    const Flexible(
                      child: Text(
                        'Sprich oder tippe …',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

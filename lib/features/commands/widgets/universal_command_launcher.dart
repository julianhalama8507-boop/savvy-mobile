import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/design/world_palette.dart';
import '../../../core/theme/app_colors.dart';
import 'universal_command_sheet.dart';

/// The compact, centered voice/text entry point docked above the world
/// navigation bar. Presentational: it only opens the universal command sheet.
class UniversalCommandLauncher extends ConsumerWidget {
  const UniversalCommandLauncher({super.key});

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
          excludeSemantics: true,
          child: Material(
            color: AppColors.surfaceElevated,
            shape: StadiumBorder(
              side: BorderSide(color: accent.withValues(alpha: 0.5)),
            ),
            child: InkWell(
              key: const Key('universal-command-launcher'),
              customBorder: const StadiumBorder(),
              onTap: () => showUniversalCommandSheet(context),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, maxWidth: 280),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.mic_rounded, color: accent, size: 22),
                      const SizedBox(width: 8),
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
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../core/design/motion.dart';
import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';

/// A shared world-tinted refresh indicator wrapper, so pull-to-refresh shows
/// the world's accent instead of a generic colour. The root screen no longer
/// has navigation chrome of its own (see `root_shell.dart` and
/// `world_card_pager.dart`); this stays here as the world-accent language for
/// refreshable card bodies.
class WorldRefresh extends StatelessWidget {
  const WorldRefresh({
    super.key,
    required this.world,
    required this.onRefresh,
    required this.child,
  });

  final SavvyWorld world;
  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: world.accent,
      backgroundColor: AppColors.surfaceElevated,
      onRefresh: onRefresh,
      child: child,
    );
  }
}

/// Shared world transition timing for programmatic page moves.
///
/// With [reduceMotion] the pager jumps instead of gliding.
void animateToWorld(
  PageController controller,
  int index, {
  bool reduceMotion = false,
}) {
  if (!controller.hasClients) return;
  if (reduceMotion) {
    controller.jumpToPage(index);
    return;
  }
  controller.animateToPage(
    index,
    duration: Motion.world,
    curve: Motion.emphasizedCurve,
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/motion.dart';
import '../../core/theme/app_colors.dart';
import 'undo_controller.dart';

/// The reserved Undo slot between the persistent header and the World Card:
/// a right-aligned band that is empty (zero height) until a reversible
/// mutation succeeded, then shows the red X for at most ten seconds.
///
/// It is a layout slot, not a floating overlay, so it can never cover the
/// card's expand/collapse control, the gear or the capture controls.
class UndoSlot extends ConsumerWidget {
  const UndoSlot({super.key});

  /// Height of the band while the X is visible.
  static const double height = 44;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(undoControllerProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final action = state.current;

    Widget? content;
    if (action != null) {
      content = Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 20),
          child: _UndoButton(
            label: action.label,
            busy: state.reverting,
            onPressed: () => ref.read(undoControllerProvider.notifier).undo(),
          ),
        ),
      );
    } else if (state.error != null) {
      content = Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 20),
          child: TextButton.icon(
            key: const Key('undo-error'),
            onPressed:
                () => ref.read(undoControllerProvider.notifier).dismissError(),
            icon: const Icon(Icons.error_outline_rounded, size: 18),
            label: Text(
              state.error!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }

    return AnimatedSize(
      duration: reduceMotion ? Duration.zero : Motion.fast,
      curve: Motion.standardCurve,
      alignment: Alignment.topCenter,
      child: SizedBox(
        key: const Key('undo-slot'),
        height: content == null ? 0 : height,
        width: double.infinity,
        child: content,
      ),
    );
  }
}

class _UndoButton extends StatelessWidget {
  const _UndoButton({
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      key: const Key('undo-button'),
      tooltip: 'Rückgängig: $label',
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        backgroundColor: AppColors.error,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.error.withValues(alpha: 0.7),
        disabledForegroundColor: Colors.white,
        elevation: 3,
        shadowColor: AppColors.error.withValues(alpha: 0.5),
        shape: const CircleBorder(),
      ),
      onPressed: busy ? null : onPressed,
      icon:
          busy
              ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
              : const Icon(Icons.close_rounded, size: 24),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../preauth_stage.dart';
import 'account_step_view.dart';
import 'name_step_view.dart';
import 'polar_auth_card.dart';

/// POL-57 Phase 3/4 — the stable outer card that hosts the Name and
/// Account steps as one visual surface (see [PolarAuthCard] for the
/// shared card shell/frosted-input styling).
///
/// The Name -> Account transition reads as a morph/evolution of the same
/// card, not a screen swap: [AuthCardShell] itself stays mounted (its
/// position in `PreAuthScreen`'s widget tree never changes) while an inner
/// [AnimatedSize] + [AnimatedSwitcher] cross-fades between [NameStepView]
/// and [AccountStepView]. No new navigation route is created.
class AuthCardShell extends StatelessWidget {
  const AuthCardShell({
    super.key,
    required this.stage,
    required this.initialName,
    required this.onNameSubmitted,
    required this.onBackToColdOpen,
    required this.onBackToName,
  });

  /// Must be [PreAuthStage.name] or [PreAuthStage.account].
  final PreAuthStage stage;
  final String initialName;
  final ValueChanged<String> onNameSubmitted;
  final VoidCallback onBackToColdOpen;
  final VoidCallback onBackToName;

  Widget _stepContent() =>
      stage == PreAuthStage.name
          ? NameStepView(
            key: const ValueKey('name'),
            initialValue: initialName,
            onBack: onBackToColdOpen,
            onSubmit: onNameSubmitted,
          )
          : AccountStepView(
            key: const ValueKey('account'),
            displayName: initialName,
            onBack: onBackToName,
          );

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return PolarAuthCard(
      // Reduced motion: swap the step content directly, with no animated
      // primitive in the tree at all — `AnimatedSize` does not tolerate a
      // `Duration.zero` (it restarts its controller mid-layout), so the
      // correct way to honour reduced motion here is to bypass it
      // entirely, matching `AppearFadeSlide`'s convention elsewhere in
      // the app.
      child:
          reduceMotion
              ? _stepContent()
              : AnimatedSize(
                duration: Motion.emphasized,
                curve: Motion.emphasizedCurve,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: Motion.emphasized,
                  switchInCurve: Motion.emphasizedCurve,
                  switchOutCurve: Motion.standardCurve,
                  transitionBuilder:
                      (child, animation) =>
                          FadeTransition(opacity: animation, child: child),
                  child: _stepContent(),
                ),
              ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../preauth_stage.dart';
import 'account_step_view.dart';
import 'name_step_view.dart';
import 'polar_auth_card.dart';

/// POL-57 Phase 3/4 — the stable outer card that hosts the Account and
/// Name steps as one visual surface (see [PolarAuthCard] for the
/// shared card shell/frosted-input styling).
///
/// The Account -> Name transition reads as a morph/evolution of the same
/// card, not a screen swap: [AuthCardShell] itself stays mounted (its
/// position in `PreAuthScreen`'s widget tree never changes) while an inner
/// [AnimatedSize] + [AnimatedSwitcher] cross-fades between [NameStepView]
/// and [AccountStepView]. No new navigation route is created.
class AuthCardShell extends StatelessWidget {
  const AuthCardShell({
    super.key,
    required this.stage,
    required this.initialEmail,
    required this.initialPassword,
    required this.initialName,
    required this.onAccountSubmitted,
    required this.onBackToColdOpen,
    required this.onBackToAccount,
  });

  /// Must be [PreAuthStage.account] or [PreAuthStage.name].
  final PreAuthStage stage;
  final String initialEmail;
  final String initialPassword;
  final String initialName;
  final void Function(String email, String password) onAccountSubmitted;
  final VoidCallback onBackToColdOpen;

  /// Called with the name typed so far so it survives the round trip.
  final ValueChanged<String> onBackToAccount;

  Widget _stepContent() =>
      stage == PreAuthStage.account
          ? AccountStepView(
            key: const ValueKey('account'),
            initialEmail: initialEmail,
            initialPassword: initialPassword,
            onBack: onBackToColdOpen,
            onSubmit: onAccountSubmitted,
          )
          : NameStepView(
            key: const ValueKey('name'),
            initialName: initialName,
            email: initialEmail,
            password: initialPassword,
            onBack: onBackToAccount,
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

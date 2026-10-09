import 'package:flutter/material.dart';

import '../../core/design/motion.dart';
import '../../core/theme/app_colors.dart';
import '../auth/widgets/login_screen.dart';
import 'preauth_stage.dart';
import 'widgets/auth_card_shell.dart';
import 'widgets/calibration_line.dart';
import 'widgets/cold_open_view.dart';
import 'widgets/polar_background.dart';

/// POL-57 Phase 3/4 — the unauthenticated entry experience [AppGate]
/// mounts whenever `sessionControllerProvider` resolves to `null`.
///
/// Owns one small, explicit, transient [PreAuthStage] state machine —
/// never persisted to backend or local storage, so a user who closes the
/// app before finishing account creation safely restarts at
/// [PreAuthStage.coldOpen] next launch. All four stages render inside this
/// single screen; there is no new navigation route, and a successful
/// login/register never navigates manually — [AppGate] rebuilds naturally
/// once `sessionControllerProvider` resolves to a non-null session.
///
/// Phase 4: [PolarBackground] runs at [PolarWorldIntensity.rich] only on
/// [PreAuthStage.coldOpen] (the master screen) and [PolarWorldIntensity
/// .quiet] on every other stage, per the frozen "same world, different
/// focus levels" art direction. [CalibrationLine] is rendered once here,
/// above the stage-switching content, so it never re-fades during a
/// stage transition.
class PreAuthScreen extends StatefulWidget {
  const PreAuthScreen({super.key});

  @override
  State<PreAuthScreen> createState() => _PreAuthScreenState();
}

class _PreAuthScreenState extends State<PreAuthScreen> {
  PreAuthStage _stage = PreAuthStage.coldOpen;

  // Transient, in-memory only (never persisted): account credentials are
  // collected first and held here until the Name step can submit ONE
  // canonical register call with every required field.
  String _email = '';
  String _password = '';
  String _displayName = '';

  void _goToAccount() => setState(() => _stage = PreAuthStage.account);
  void _goToColdOpen() => setState(() => _stage = PreAuthStage.coldOpen);
  void _goToExistingLogin() =>
      setState(() => _stage = PreAuthStage.existingLogin);

  void _onAccountSubmitted(String email, String password) {
    setState(() {
      _email = email;
      _password = password;
      _stage = PreAuthStage.name;
    });
  }

  void _onBackToAccount(String nameSoFar) {
    setState(() {
      _displayName = nameSoFar;
      _stage = PreAuthStage.account;
    });
  }

  /// Groups [PreAuthStage.account] and [PreAuthStage.name] under one key so
  /// the top-level [AnimatedSwitcher] treats that transition as a no-op
  /// (same widget identity) — [AuthCardShell] handles that morph itself via
  /// its own inner [AnimatedSize]/[AnimatedSwitcher], per the "same
  /// card/surface" requirement.
  String get _stageGroupKey => switch (_stage) {
    PreAuthStage.coldOpen => 'coldOpen',
    PreAuthStage.account || PreAuthStage.name => 'authCard',
    PreAuthStage.existingLogin => 'login',
  };

  Widget get _stageContent => switch (_stage) {
    PreAuthStage.coldOpen => ColdOpenView(
      onPrimary: _goToAccount,
      onSecondary: _goToExistingLogin,
    ),
    PreAuthStage.account || PreAuthStage.name => AuthCardShell(
      stage: _stage,
      initialEmail: _email,
      initialPassword: _password,
      initialName: _displayName,
      onAccountSubmitted: _onAccountSubmitted,
      onBackToColdOpen: _goToColdOpen,
      onBackToAccount: _onBackToAccount,
    ),
    PreAuthStage.existingLogin => LoginScreen(onBack: _goToColdOpen),
  };

  PolarWorldIntensity get _worldIntensity =>
      _stage == PreAuthStage.coldOpen
          ? PolarWorldIntensity.rich
          : PolarWorldIntensity.quiet;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Scaffold(
      // The keyboard must never resize the Polar world (see
      // PolarAuthCard); the card scrolls itself above the keyboard.
      resizeToAvoidBottomInset: false,
      backgroundColor: AppColors.polarSkyDeep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PolarBackground(intensity: _worldIntensity),
          SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child:
                      reduceMotion
                          ? KeyedSubtree(
                            key: ValueKey(_stageGroupKey),
                            child: _stageContent,
                          )
                          : AnimatedSwitcher(
                            duration: Motion.world,
                            switchInCurve: Motion.emphasizedCurve,
                            switchOutCurve: Motion.standardCurve,
                            transitionBuilder:
                                (child, animation) => FadeTransition(
                                  opacity: animation,
                                  child: child,
                                ),
                            child: KeyedSubtree(
                              key: ValueKey(_stageGroupKey),
                              child: _stageContent,
                            ),
                          ),
                ),
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: CalibrationLine(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

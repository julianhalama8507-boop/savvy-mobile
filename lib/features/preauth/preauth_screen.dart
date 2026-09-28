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
  String _displayName = '';

  void _goToName() => setState(() => _stage = PreAuthStage.name);
  void _goToColdOpen() => setState(() => _stage = PreAuthStage.coldOpen);
  void _goToExistingLogin() =>
      setState(() => _stage = PreAuthStage.existingLogin);
  void _goBackToName() => setState(() => _stage = PreAuthStage.name);

  void _onNameSubmitted(String name) {
    setState(() {
      _displayName = name;
      _stage = PreAuthStage.account;
    });
  }

  /// Groups [PreAuthStage.name] and [PreAuthStage.account] under one key so
  /// the top-level [AnimatedSwitcher] treats that transition as a no-op
  /// (same widget identity) — [AuthCardShell] handles that morph itself via
  /// its own inner [AnimatedSize]/[AnimatedSwitcher], per the "same
  /// card/surface" requirement.
  String get _stageGroupKey => switch (_stage) {
    PreAuthStage.coldOpen => 'coldOpen',
    PreAuthStage.name || PreAuthStage.account => 'authCard',
    PreAuthStage.existingLogin => 'login',
  };

  Widget get _stageContent => switch (_stage) {
    PreAuthStage.coldOpen => ColdOpenView(
      onPrimary: _goToName,
      onSecondary: _goToExistingLogin,
    ),
    PreAuthStage.name || PreAuthStage.account => AuthCardShell(
      stage: _stage,
      initialName: _displayName,
      onNameSubmitted: _onNameSubmitted,
      onBackToColdOpen: _goToColdOpen,
      onBackToName: _goBackToName,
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

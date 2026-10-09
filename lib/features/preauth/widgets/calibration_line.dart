import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// POL-57 Phase 4 — the thin, calm top calibration/progress line (zone A
/// of the frozen composition).
///
/// Deliberately not a literal "step 1 of 3" progress indicator — it never
/// changes shape or advances a fill as [PreAuthScreen] moves between
/// stages, it's a constant, quiet system-indicator presence that ties
/// every PreAuth screen to the same calm world. Rendered once at
/// [PreAuthScreen] level (not per-stage), so it never re-fades during a
/// stage transition.
class CalibrationLine extends StatelessWidget {
  const CalibrationLine({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Center(
          child: FractionallySizedBox(
            widthFactor: 0.32,
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: AppColors.calibrationGlow.withValues(alpha: 0.5),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.calibrationGlow.withValues(alpha: 0.35),
                    blurRadius: 10,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

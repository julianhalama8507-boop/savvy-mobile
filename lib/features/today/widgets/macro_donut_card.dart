import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/world_palette.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../models/today_models.dart';
import '../state/today_controller.dart';

/// SPEC-003.1 — Macronutrient Donut & Timeline.
///
/// Replaces the removed bottom calorie bar with a single, engaging widget:
///  * an open-center donut chart animating the daily caloric progress,
///  * three harmonious mini indicators for protein / carbs / fat,
///  * an expandable, vertically scrollable timeline of all meals of the day
///    — SPEC-016B: with a real "Erledigt" completion affordance on each
///    still-pending entry (see [_MealTimeline]).
///
/// The donut sweep re-animates whenever the macros change (e.g. after a
/// Magic Tap), driven by a keyed [TweenAnimationBuilder].
class MacroDonutCard extends StatefulWidget {
  const MacroDonutCard({
    super.key,
    required this.macros,
    required this.plan,
    required this.recipeNameFor,
    this.onOpenNutrition,
  });

  /// Opens the nested Nutrition screen. When null the explicit "Ernährung"
  /// affordance is not shown.
  final VoidCallback? onOpenNutrition;

  final MacroSummary macros;
  final List<MealPlanItem> plan;

  /// Resolves a recipe name for a plan entry (today's recommendation is the
  /// only recipe payload the backend delivers, so unknown ids fall back to
  /// the slot label).
  final String? Function(String? recipeId) recipeNameFor;

  @override
  State<MacroDonutCard> createState() => _MacroDonutCardState();
}

class _MacroDonutCardState extends State<MacroDonutCard> {
  bool _expanded = false;

  void _toggle() {
    HapticFeedback.selectionClick();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final macros = widget.macros;
    // `MacroSummary.pct` is a RATIO (0..1), not a percentage: the backend
    // computes `total / goal` in `savvy/domain/calories.py` — the same
    // convention as `efficiency_pct` and `kcal_pct`. Dividing by 100 here
    // shrank a 30 % day (900/3000 kcal) to a 0.3 % sweep, so the ring
    // looked permanently empty.
    final fraction = macros.pct.clamp(0.0, 1.0).toDouble();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _toggle,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Wrap (not Row): at narrow widths / large text the label and the
              // trailing controls flow onto two lines instead of overflowing.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('KALORIEN & MAKROS',
                      style: theme.textTheme.labelMedium
                          ?.copyWith(color: SavvyWorld.nutrition.accent)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onOpenNutrition != null)
                        Flexible(
                          child: TextButton(
                            key: const Key('open-nutrition-button'),
                            onPressed: widget.onOpenNutrition,
                            style: TextButton.styleFrom(
                              foregroundColor: SavvyWorld.nutrition.accent,
                              minimumSize: const Size(48, 40),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('Ernährung ›'),
                          ),
                        ),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        child: const Icon(Icons.expand_more_rounded,
                            size: 20, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  // Narrow width and/or large text: stack the donut above the
                  // macro bars instead of squeezing them side by side.
                  final textFactor =
                      (MediaQuery.textScalerOf(context).scale(14) / 14)
                          .clamp(1.0, 2.0);
                  final stacked = constraints.maxWidth < 290 * textFactor;
                  final donut = _AnimatedDonut(
                    // Re-keying on the value restarts the sweep animation
                    // after every state change (Magic Tap, quick add, …).
                    key: ValueKey<double>(macros.total),
                    fraction: fraction,
                    over: macros.over,
                    centerTop: macros.total.toStringAsFixed(0),
                    centerBottom: '/ ${macros.goal} kcal',
                  );
                  final indicators = Column(
                    children: [
                      _MacroIndicator(
                        label: 'Protein',
                        value: macros.protein,
                        goal: macros.proteinGoal,
                        color: AppColors.success,
                        stacked: stacked,
                      ),
                      const SizedBox(height: 10),
                      _MacroIndicator(
                        label: 'Carbs',
                        value: macros.carbs,
                        goal: macros.carbsGoal,
                        color: AppColors.secondaryAccent,
                        stacked: stacked,
                      ),
                      const SizedBox(height: 10),
                      _MacroIndicator(
                        label: 'Fett',
                        value: macros.fat,
                        goal: macros.fatGoal,
                        color: AppColors.warning,
                        stacked: stacked,
                      ),
                    ],
                  );
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(child: donut),
                        const SizedBox(height: 16),
                        indicators,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      donut,
                      const SizedBox(width: 18),
                      Expanded(child: indicators),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                macros.over
                    ? '${(-macros.remaining).toStringAsFixed(0)} kcal über Ziel'
                    : 'Noch ${macros.remaining.toStringAsFixed(0)} kcal übrig · '
                        'Tippen für die Mahlzeiten-Timeline',
                style: theme.textTheme.bodySmall?.copyWith(
                  color:
                      macros.over ? AppColors.warning : AppColors.textMuted,
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _expanded
                    ? _MealTimeline(
                        plan: widget.plan,
                        recipeNameFor: widget.recipeNameFor,
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The open-center donut with an animated sweep and a soft glow.
class _AnimatedDonut extends StatelessWidget {
  const _AnimatedDonut({
    super.key,
    required this.fraction,
    required this.over,
    required this.centerTop,
    required this.centerBottom,
  });

  final double fraction;
  final bool over;
  final String centerTop;
  final String centerBottom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 116,
      height: 116,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: fraction),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, animated, _) => CustomPaint(
          painter: _DonutPainter(fraction: animated, over: over),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                Text(
                  centerTop,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: over ? AppColors.warning : AppColors.textPrimary,
                  ),
                ),
                Text(
                  centerBottom,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.textMuted, fontSize: 11),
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

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.fraction, required this.over});

  final double fraction;
  final bool over;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 11.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const startAngle = -math.pi / 2;
    final sweep = 2 * math.pi * fraction.clamp(0.0, 1.0);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = AppColors.surfaceElevated;
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);

    if (sweep <= 0) return;

    // SPEC-010: the calorie ring carries the green Nutrition-world accent
    // (the over-goal state still ramps warning → error).
    final colors = over
        ? const [AppColors.warning, AppColors.error]
        : [
            SavvyWorld.nutrition.accent,
            SavvyWorld.nutrition.accent.withValues(alpha: 0.65),
          ];
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: startAngle,
        endAngle: startAngle + 2 * math.pi,
        colors: colors,
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);

    // Soft fintech glow under the arc.
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke + 5
      ..strokeCap = StrokeCap.round
      ..color = colors.first.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
    canvas.drawArc(rect, startAngle, sweep, false, glow);
    canvas.drawArc(rect, startAngle, sweep, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.fraction != fraction || old.over != over;
}

/// One of the three smaller, harmonious macro indicators.
class _MacroIndicator extends StatelessWidget {
  const _MacroIndicator({
    required this.label,
    required this.value,
    required this.goal,
    required this.color,
    this.stacked = false,
  });

  final String label;
  final double value;
  final int goal;
  final Color color;

  /// Label and value above the bar (narrow width / large text).
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fraction = goal <= 0 ? 0.0 : (value / goal).clamp(0.0, 1.0);
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.textMuted, fontSize: 11),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${value.toStringAsFixed(0)}/${goal}g',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: fraction.toDouble()),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (context, animated, _) => LinearProgressIndicator(
                value: animated,
                minHeight: 6,
                color: color,
                backgroundColor: AppColors.surfaceElevated,
              ),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: fraction.toDouble()),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (context, animated, _) => LinearProgressIndicator(
                value: animated,
                minHeight: 6,
                color: color,
                backgroundColor: AppColors.surfaceElevated,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${value.toStringAsFixed(0)}/${goal}g',
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 11,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// The revealed, vertically scrollable timeline of all meals of the day.
///
/// SPEC-016B: reconnects a real "mark done" affordance for PENDING
/// entries — the audit found `TodayController.markDone`/
/// `TodayRepository.markMealDone` survived SPEC-016A's removal of
/// `ExpandableMealCard` with no remaining UI caller. This is that caller,
/// on the one place already showing the real, live meal plan. Never shown
/// for an already-`done`/`skipped` entry. `ConsumerStatefulWidget` (not
/// `StatelessWidget`) because it needs both Riverpod access (to call the
/// existing controller — no new business logic here) and local state (one
/// in-flight plan id at a time, to block a double-submit and a
/// simultaneous second row).
class _MealTimeline extends ConsumerStatefulWidget {
  const _MealTimeline({required this.plan, required this.recipeNameFor});

  final List<MealPlanItem> plan;
  final String? Function(String? recipeId) recipeNameFor;

  static String _slotLabel(String slot) => switch (slot) {
        'breakfast' => 'Frühstück',
        'lunch' => 'Mittagessen',
        'dinner' => 'Abendessen',
        'snack' => 'Snack',
        _ => slot,
      };

  static IconData _slotIcon(String slot) => switch (slot) {
        'breakfast' => Icons.free_breakfast_rounded,
        'lunch' => Icons.lunch_dining_rounded,
        'dinner' => Icons.dinner_dining_rounded,
        'snack' => Icons.cookie_rounded,
        _ => Icons.restaurant_rounded,
      };

  @override
  ConsumerState<_MealTimeline> createState() => _MealTimelineState();
}

class _MealTimelineState extends ConsumerState<_MealTimeline> {
  /// The plan id currently being completed, if any — blocks both a
  /// repeat tap on the same row and a tap on a different row while one
  /// request is in flight.
  String? _busyPlanId;

  Future<void> _markDone(MealPlanItem entry) async {
    if (_busyPlanId != null) return;
    setState(() => _busyPlanId = entry.id);
    try {
      final result =
          await ref.read(todayControllerProvider.notifier).markDone(entry.id);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Guten Appetit! ${result.loggedKcal.toStringAsFixed(0)} kcal geloggt.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message =
          e is ApiException ? e.message : 'Aktion fehlgeschlagen.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.surfaceElevated),
      );
    } finally {
      if (mounted) setState(() => _busyPlanId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final recipeNameFor = widget.recipeNameFor;
    final theme = Theme.of(context);

    if (plan.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Text(
          'Für heute sind noch keine Mahlzeiten geplant.',
          style:
              theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TIMELINE HEUTE', style: theme.textTheme.labelMedium),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const ClampingScrollPhysics(),
              itemCount: plan.length,
              itemBuilder: (context, index) {
                final entry = plan[index];
                final done = entry.isDone;
                final skipped = !done && !entry.isPending;
                final color = done
                    ? AppColors.success
                    : skipped
                        ? AppColors.textMuted
                        : AppColors.primaryAccent;
                final name = recipeNameFor(entry.recipeId) ??
                    _MealTimeline._slotLabel(entry.slot);
                final busy = _busyPlanId == entry.id;

                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: color.withValues(alpha: 0.5)),
                            ),
                            child: Icon(_MealTimeline._slotIcon(entry.slot),
                                size: 16, color: color),
                          ),
                          if (index != plan.length - 1)
                            Expanded(
                              child: Container(
                                width: 2,
                                margin:
                                    const EdgeInsets.symmetric(vertical: 3),
                                color: AppColors.border,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                              bottom: index == plan.length - 1 ? 0 : 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  Text(
                                    '${entry.plannedKcal} kcal',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${_MealTimeline._slotLabel(entry.slot)} · '
                                      '${done ? 'gegessen ✓' : skipped ? 'übersprungen' : 'geplant'}'
                                      '${entry.isPending && entry.restrictionsUnreviewed ? ' · Verträglichkeit nicht geprüft' : ''}',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: color,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  // SPEC-016B: the real "mark done" tap
                                  // target — only for a still-PENDING
                                  // entry, never for one already done or
                                  // skipped.
                                  if (entry.isPending)
                                    _MarkDoneButton(
                                      busy: busy,
                                      disabled: _busyPlanId != null && !busy,
                                      onTap: () => _markDone(entry),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact "Erledigt" tap target for one pending meal-timeline row.
/// [disabled] is true while a DIFFERENT row's completion is in flight
/// (never this one's own — that state renders the spinner instead).
class _MarkDoneButton extends StatelessWidget {
  const _MarkDoneButton({
    required this.busy,
    required this.disabled,
    required this.onTap,
  });

  final bool busy;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: (busy || disabled) ? null : onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: busy
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 15,
                    color: disabled
                        ? AppColors.textMuted.withValues(alpha: 0.5)
                        : AppColors.success,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    'Erledigt',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: disabled
                          ? AppColors.textMuted.withValues(alpha: 0.5)
                          : AppColors.success,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

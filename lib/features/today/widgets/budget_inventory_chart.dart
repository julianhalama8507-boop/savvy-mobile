import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/theme/app_colors.dart';
import '../../finance/models/finance_models.dart';
import '../../finance/state/finance_controller.dart';
import '../../kitchen/state/inventory_controller.dart';

/// SPEC-003.1 — The "Fintech-Grade" Double-Curve Chart.
///
/// The primary financial tile at the bottom of the dashboard grid. On every
/// load *and* every state change (Magic Tap, quick add, checkout, discard)
/// the chart re-runs its high-speed sci-fi tracing animation, drawing both
/// layers from Day 1 of the month up to the present day:
///
///  * **Layer 1 — Budget Drain**: a crisp step function of the remaining
///    monthly budget, anchored exactly to the backend figures
///    (`FinanceStatusOut.budget/spent/remaining` + the 7-day daily series).
///  * **Layer 2 — Inventory Asset Value**: a smooth Catmull-Rom spline of
///    the fridge/pantry value. The backend does not ship a value history
///    yet, so [ChartSeries.build] reconstructs it deterministically from
///    real aggregates (current live inventory value, monthly asset
///    purchases, daily consumption) — no random dummy data. Once SPEC-004
///    delivers `GET /finance/{ws}/asset-history`, only the builder swaps.
///
/// Smart footer: remaining monthly budget bottom-left, the WG-Ledger net
/// balance as a high-visibility badge bottom-right.
class BudgetInventoryChartCard extends ConsumerWidget {
  const BudgetInventoryChartCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final finance = ref.watch(financeControllerProvider);
    final kitchen = ref.watch(inventoryControllerProvider);

    // Live inventory value: prefer the real-time sum of the loaded items
    // (reacts instantly to optimistic quick adds), fall back to the backend
    // aggregate while the kitchen payload streams in.
    final overview = finance.valueOrNull;
    if (overview == null) {
      return const _ChartShell(
        child: SizedBox(
          height: 168,
          child: Center(
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }

    final liveInventoryValue = kitchen.valueOrNull?.items
            .fold<double>(0, (sum, i) => sum + i.totalValue) ??
        overview.status.inventoryAssetValue;

    final series = ChartSeries.build(
      overview: overview,
      currentInventoryValue: liveInventoryValue,
    );

    return _ChartShell(
      onTap: () =>
          ref.read(selectedTabProvider.notifier).select(SavvyTab.finance),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('BUDGET VS. INVENTAR-WERT',
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.copyWith(fontSize: 11)),
              const Spacer(),
              // Each curve is scaled independently (see _DoubleCurvePainter),
              // so the legend carries the absolute figure — the shape shows
              // the trend, the number shows the magnitude.
              _LegendDot(
                color: AppColors.secondaryAccent,
                label: 'Budget ${overview.status.remaining.toStringAsFixed(0)} €',
              ),
              const SizedBox(width: 10),
              _LegendDot(
                color: AppColors.success,
                label: 'Vorrat ${liveInventoryValue.toStringAsFixed(0)} €',
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 130,
            width: double.infinity,
            child: _TracingChart(series: series),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: _BudgetFooter(status: overview.status)),
              const SizedBox(width: 10),
              _WgDebtBadge(overview: overview),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChartShell extends StatelessWidget {
  const _ChartShell({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.purple.withValues(alpha: 0.35)),
            // The Dashboard's signature graph card: a premium purple wash
            // (dark violet → deep purple → bright purple) instead of the
            // flat gray card every other tile uses, so it feels integrated
            // with the world's Dashboard-purple identity.
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF2A174D),
                Color(0xFF5B21B6),
                Color(0xFF3A2166),
              ],
              stops: [0.0, 0.55, 1.0],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: child,
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// Smart footer, bottom-left: the remaining monthly budget.
class _BudgetFooter extends StatelessWidget {
  const _BudgetFooter({required this.status});

  final FinanceStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overspent = status.remaining < 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'BUDGET ÜBRIG',
          style: theme.textTheme.labelMedium?.copyWith(fontSize: 10),
        ),
        const SizedBox(height: 2),
        Text(
          '${status.remaining.toStringAsFixed(2)} €',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: overspent ? AppColors.error : AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// Smart footer, bottom-right: the WG-Ledger net balance as an exclusive,
/// high-visibility user badge.
class _WgDebtBadge extends StatelessWidget {
  const _WgDebtBadge({required this.overview});

  final FinanceOverview overview;

  @override
  Widget build(BuildContext context) {
    double net = 0;
    for (final entry in overview.openLedger) {
      if (entry.debtor.toLowerCase() == 'du') net -= entry.amount;
      if (entry.creditor.toLowerCase() == 'du') net += entry.amount;
    }

    final settled = overview.openLedger.isEmpty || net == 0;
    final Color accent = settled
        ? AppColors.textMuted
        : net > 0
            ? AppColors.success
            : AppColors.warning;
    final String text = settled
        ? 'WG ausgeglichen'
        : net > 0
            ? 'WG: +${net.toStringAsFixed(2)} €'
            : 'WG: −${net.abs().toStringAsFixed(2)} €';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: settled ? 0.08 : 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.55)),
        boxShadow: settled
            ? const []
            : [
                BoxShadow(
                  color: accent.withValues(alpha: 0.25),
                  blurRadius: 12,
                ),
              ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            settled ? Icons.check_circle_rounded : Icons.group_rounded,
            size: 14,
            color: accent,
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Series model & deterministic builder
// ---------------------------------------------------------------------------

/// The two day-indexed series of the chart, from Day 1 (start of the login
/// history month) to today. Both series share the € axis.
class ChartSeries {
  const ChartSeries({required this.budget, required this.inventory});

  /// Remaining monthly budget per day (step function).
  final List<double> budget;

  /// Reconstructed inventory asset value per day (smooth spline).
  final List<double> inventory;

  /// Change-detection key — any tick of the underlying live data restarts
  /// the tracing animation.
  String get signature =>
      '${budget.length}:${budget.isEmpty ? 0 : budget.last.toStringAsFixed(2)}'
      ':${inventory.isEmpty ? 0 : inventory.last.toStringAsFixed(2)}'
      ':${budget.fold<double>(0, (a, b) => a + b).toStringAsFixed(1)}';

  /// Builds both series deterministically from the live backend aggregates.
  ///
  /// Budget layer: exact daily totals for the last 7 days
  /// (`EfficiencyOut.spending_last_7_days`); the spend before that window is
  /// spread evenly so the cumulative total ties out to `status.spent` and
  /// the final value equals `status.remaining` to the cent.
  ///
  /// Inventory layer: reconstructed backwards from today's live value —
  /// asset purchases (`asset_purchases_month`) flow in on periodic shopping
  /// days, daily consumption flows out — yielding the characteristic
  /// saw-tooth "fill up, eat down" asset curve. Deterministic, aggregates
  /// tie out, and it is replaced 1:1 by the SPEC-004 history endpoint.
  factory ChartSeries.build({
    required FinanceOverview overview,
    required double currentInventoryValue,
  }) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monthStart = DateTime(now.year, now.month, 1);
    final dayCount = today.difference(monthStart).inDays + 1;

    final status = overview.status;
    final efficiency = overview.efficiency;

    // Map date → actual spend for the 7-day window.
    final actuals = <DateTime, double>{};
    var actualSum = 0.0;
    for (final day in efficiency.spendingLast7Days) {
      final key = DateTime(day.date.year, day.date.month, day.date.day);
      if (!key.isBefore(monthStart) && !key.isAfter(today)) {
        actuals[key] = day.total;
        actualSum += day.total;
      }
    }

    // Even spread for the pre-window days so cumulative == status.spent.
    var preWindowDays = 0;
    for (var i = 0; i < dayCount; i++) {
      final day = monthStart.add(Duration(days: i));
      if (!actuals.containsKey(day)) preWindowDays++;
    }
    final residualSpend = math.max(0.0, status.spent - actualSum);
    final evenSpend = preWindowDays == 0 ? 0.0 : residualSpend / preWindowDays;

    double spendOn(DateTime day) => actuals[day] ?? evenSpend;

    // --- Layer 1: budget drain (remaining budget after each day). ---
    //
    // Index 0 is the month-start BASELINE (nothing spent yet). Without it
    // the very first plotted value already had day 1's spend subtracted —
    // and on the 1st of a month the series had a single point, which made
    // the painter bail out at `budget.length < 2` and render an empty card.
    final budgetSeries = <double>[status.budget];
    var running = status.budget;
    for (var i = 0; i < dayCount; i++) {
      running -= spendOn(monthStart.add(Duration(days: i)));
      budgetSeries.add(running);
    }
    if (budgetSeries.isNotEmpty) {
      // Absorb rounding drift so the endpoint is exactly the live figure.
      budgetSeries[budgetSeries.length - 1] = status.remaining;
    }

    // --- Layer 2: inventory asset value, reconstructed backwards. ---
    const shoppingInterval = 3; // one restock roughly every 3 days
    final shoppingDays = math.max(1, (dayCount / shoppingInterval).ceil());
    final inflowPerShoppingDay = status.assetPurchasesMonth <= 0
        ? 0.0
        : status.assetPurchasesMonth / shoppingDays;
    final totalOutflow = efficiency.consumedEur + efficiency.wastedEur;
    final spentTotal = math.max(status.spent, 0.0001);

    // Same length as the budget layer (baseline + one point per day) so
    // both curves share the x axis 1:1.
    final pointCount = dayCount + 1;
    final inventorySeries = List<double>.filled(pointCount, 0);
    inventorySeries[pointCount - 1] = math.max(0, currentInventoryValue);
    for (var i = pointCount - 2; i >= 0; i--) {
      final nextIndex = i + 1;
      final nextDay = monthStart.add(Duration(days: nextIndex - 1));
      final isShoppingDay = nextIndex % shoppingInterval == 0;
      final inflow = isShoppingDay ? inflowPerShoppingDay : 0.0;
      // Consumption share of that day's budget-relevant spend.
      final outflow = totalOutflow <= 0
          ? spendOn(nextDay)
          : spendOn(nextDay) * (totalOutflow / spentTotal).clamp(0.0, 1.5);
      final previous =
          (inventorySeries[nextIndex] - inflow + outflow).clamp(0.0, 1e9);
      inventorySeries[i] = previous.toDouble();
    }

    return ChartSeries(budget: budgetSeries, inventory: inventorySeries);
  }
}

// ---------------------------------------------------------------------------
// The animated tracing chart
// ---------------------------------------------------------------------------

class _TracingChart extends StatefulWidget {
  const _TracingChart({required this.series});

  final ChartSeries series;

  @override
  State<_TracingChart> createState() => _TracingChartState();
}

class _TracingChartState extends State<_TracingChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final Animation<double> _trace = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutQuart,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant _TracingChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reactivity: any state change (Magic Tap, quick add, checkout, …)
    // changes the series signature and re-runs the tracing animation.
    if (oldWidget.series.signature != widget.series.signature) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _trace,
      builder: (context, _) => CustomPaint(
        painter: _DoubleCurvePainter(
          series: widget.series,
          progress: _trace.value,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _DoubleCurvePainter extends CustomPainter {
  const _DoubleCurvePainter({required this.series, required this.progress});

  final ChartSeries series;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final budget = series.budget;
    final inventory = series.inventory;
    if (budget.length < 2 || inventory.length < 2 || size.width <= 0) {
      return;
    }

    // ONE SCALE PER SERIES.
    //
    // Both layers are euros, but they live two orders of magnitude apart: a
    // monthly budget of ~1000 € against a fridge worth ~40 €. On a single
    // shared axis anchored at 0 the budget curve is pinned to the top edge
    // and the inventory curve to the baseline — both render as dead
    // horizontal lines no matter how the underlying values move. Each
    // series therefore gets its own min/max band; the absolute figures stay
    // readable in the legend and in the footer, so nothing is hidden.
    _Scale scaleFor(List<double> values) {
      var lo = values.first;
      var hi = values.first;
      for (final v in values) {
        lo = math.min(lo, v);
        hi = math.max(hi, v);
      }
      // A genuinely flat series must sit mid-height, not on an edge.
      if ((hi - lo).abs() < 0.005) {
        final pad = math.max(1.0, hi.abs() * 0.1);
        lo -= pad;
        hi += pad;
      } else {
        final pad = (hi - lo) * 0.12;
        lo -= pad;
        hi += pad;
      }
      return _Scale(lo, hi);
    }

    final budgetScale = scaleFor(budget);
    final inventoryScale = scaleFor(inventory);

    double mapX(int index, int count) =>
        count <= 1 ? 0 : index / (count - 1) * size.width;
    double mapY(double value, _Scale scale) =>
        size.height - ((value - scale.lo) / scale.span) * size.height;

    _paintGrid(canvas, size);

    // Layer 1 — budget step function.
    final budgetPath = Path()
      ..moveTo(mapX(0, budget.length), mapY(budget[0], budgetScale));
    for (var i = 1; i < budget.length; i++) {
      final x = mapX(i, budget.length);
      budgetPath.lineTo(x, mapY(budget[i - 1], budgetScale)); // horizontal
      budgetPath.lineTo(x, mapY(budget[i], budgetScale)); // vertical drop
    }

    // Layer 2 — inventory Catmull-Rom spline.
    final points = <Offset>[
      for (var i = 0; i < inventory.length; i++)
        Offset(mapX(i, inventory.length), mapY(inventory[i], inventoryScale)),
    ];
    final splinePath = _catmullRomPath(points);

    _paintTracedFill(
      canvas: canvas,
      size: size,
      path: splinePath,
      color: AppColors.success,
    );
    _paintTracedLine(
      canvas: canvas,
      path: splinePath,
      color: AppColors.success,
      strokeWidth: 2.4,
    );
    _paintTracedLine(
      canvas: canvas,
      path: budgetPath,
      color: AppColors.primaryAccent,
      strokeWidth: 2.2,
    );
  }

  /// Decorative baseline grid. It carries no euro value any more — with one
  /// scale per series a shared zero line would be a lie, so it is gone; the
  /// footer states the remaining budget exactly.
  void _paintGrid(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  /// Draws the leading portion of [path] (glow + core) up to [progress],
  /// with a bright tracer head — the sci-fi/fintech drawing effect.
  void _paintTracedLine({
    required Canvas canvas,
    required Path path,
    required Color color,
    required double strokeWidth,
  }) {
    final traced = _extract(path, progress);
    if (traced == null) return;

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color.withValues(alpha: 0.30)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawPath(traced.path, glow);

    final core = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    canvas.drawPath(traced.path, core);

    // Tracer head with halo.
    final head = traced.head;
    canvas.drawCircle(
      head,
      7,
      Paint()
        ..color = color.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(head, 3, Paint()..color = Colors.white);
    canvas.drawCircle(
      head,
      3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color,
    );
  }

  /// Gradient area fill under the traced portion of the spline.
  void _paintTracedFill({
    required Canvas canvas,
    required Size size,
    required Path path,
    required Color color,
  }) {
    final traced = _extract(path, progress);
    if (traced == null) return;

    final fillPath = Path.from(traced.path)
      ..lineTo(traced.head.dx, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fill = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        [
          color.withValues(alpha: 0.20 * progress),
          color.withValues(alpha: 0.0),
        ],
      );
    canvas.drawPath(fillPath, fill);
  }

  _TracedPath? _extract(Path path, double t) {
    final metrics = path.computeMetrics().toList(growable: false);
    if (metrics.isEmpty) return null;
    final total = metrics.fold<double>(0, (sum, m) => sum + m.length);
    if (total <= 0) return null;

    var remaining = total * t.clamp(0.0, 1.0);
    final out = Path();
    Offset head = Offset.zero;
    for (final metric in metrics) {
      if (remaining <= 0) break;
      final take = math.min(remaining, metric.length);
      out.addPath(metric.extractPath(0, take), Offset.zero);
      final tangent = metric.getTangentForOffset(take);
      if (tangent != null) head = tangent.position;
      remaining -= take;
    }
    return _TracedPath(path: out, head: head);
  }

  /// Converts points into a smooth Catmull-Rom-derived cubic Bezier path.
  static Path _catmullRomPath(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    if (points.length == 2) {
      path.lineTo(points[1].dx, points[1].dy);
      return path;
    }
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[math.max(0, i - 1)];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = points[math.min(points.length - 1, i + 2)];
      final c1 = Offset(
        p1.dx + (p2.dx - p0.dx) / 6,
        p1.dy + (p2.dy - p0.dy) / 6,
      );
      final c2 = Offset(
        p2.dx - (p3.dx - p1.dx) / 6,
        p2.dy - (p3.dy - p1.dy) / 6,
      );
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant _DoubleCurvePainter old) =>
      old.progress != progress || old.series.signature != series.signature;
}

/// A per-series y-band. [span] is guarded so a division can never blow up.
class _Scale {
  const _Scale(this.lo, this.hi);

  final double lo;
  final double hi;

  double get span => (hi - lo).abs() < 1e-6 ? 1.0 : hi - lo;
}

class _TracedPath {
  const _TracedPath({required this.path, required this.head});

  final Path path;
  final Offset head;
}

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation.dart';
import '../../../core/theme/app_colors.dart';
import '../../finance/models/finance_models.dart';
import '../../finance/state/finance_controller.dart';
import '../../kitchen/models/inventory_value_summary.dart';
import '../../kitchen/state/inventory_controller.dart';

/// SPEC-003.1, corrected by P1-D — the Budget/Inventory dashboard tile.
///
/// The primary financial tile at the bottom of the dashboard grid. On every
/// load *and* every state change (Magic Tap, quick add, checkout, discard)
/// the chart re-runs its tracing animation, drawing:
///
///  * **The spending line** — the real, backend-reported daily expense
///    total for each of the last 7 days (today inclusive), taken directly
///    from `EfficiencyOut.spendingLast7Days`
///    (`savvy/domain/finance/router.py::_spending_last_7_days`, which
///    guarantees exactly 7 points, zero-filled for a day with no expenses,
///    never omitted). This is a genuine historical time series — every
///    point is a real number the backend actually stored, not a value
///    derived from today's current state.
///
///    P1-D 2nd correction: an earlier version of this widget reconstructed
///    a "remaining budget" HISTORY by walking `FinanceStatus.remaining`
///    backward through the same 7 real spend totals. That looked like real
///    history but wasn't: `Workspace.monthly_budget` can change at any
///    time (`PATCH /finance/{ws}/budget`), and the backend keeps no
///    historical budget snapshot — so "today's remaining minus last week's
///    spend" does NOT reliably equal "what remaining actually was last
///    week" whenever the budget itself changed in between. The backend has
///    exactly one real historical series (daily spend); this widget now
///    draws only that, and nothing else.
///  * **The inventory legend** — a live CURRENT snapshot only (today's real,
///    truth-aware sum of loaded `InventoryItem.confirmedTotalValue` — see
///    `InventoryValueSummary`, SPEC-022A.3), never a history. Savvy has no
///    backend endpoint for historical inventory value at all, so no
///    inventory curve is drawn. When the Kitchen inventory hasn't loaded
///    yet, the legend says so explicitly rather than showing a fabricated
///    "€0"; when some items carry an unknown/unconfirmed price, the figure
///    is shown as "≥ X €" rather than implying it is exact.
///
/// Smart footer: the CURRENT remaining monthly budget bottom-left (a
/// present-moment fact, explicitly labeled and visually separated from the
/// 7-day history above it — never implied to be a historical point), the
/// WG-Ledger net balance as a high-visibility badge bottom-right.
class BudgetInventoryChartCard extends ConsumerWidget {
  const BudgetInventoryChartCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final finance = ref.watch(financeControllerProvider);
    final kitchen = ref.watch(inventoryControllerProvider);

    final overview = finance.valueOrNull;
    if (overview == null) {
      return const _ChartShell(
        child: SizedBox(
          height: 168,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
        ),
      );
    }

    // `null` means "not loaded yet" — a genuinely different state from a
    // real, loaded, empty inventory summing to an honest €0. Never conflate
    // the two (Savvy's UNKNOWN != TRUE ZERO rule).
    final inventoryValue = liveInventoryValueFromKitchen(
      kitchen.valueOrNull,
    );

    final series = SpendingSeries.fromDays(
      overview.efficiency.spendingLast7Days,
    );
    // The last real point is always today (`_spending_last_7_days` is
    // inclusive of today) — a genuine historical fact already recorded by
    // the backend, not a projection.
    final todaySpend = series.days.isEmpty ? 0.0 : series.days.last.total;

    return _ChartShell(
      onTap:
          () => ref.read(selectedTabProvider.notifier).select(SavvyTab.finance),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'AUSGABEN · LETZTE 7 TAGE',
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(fontSize: 11),
              ),
              const Spacer(),
              _LegendDot(
                color: AppColors.secondaryAccent,
                label: 'Heute ${todaySpend.toStringAsFixed(0)} €',
              ),
              const SizedBox(width: 10),
              _LegendDot(
                color: AppColors.success,
                label: _inventoryLegendLabel(inventoryValue),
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
              // A CURRENT snapshot, not a historical point — see the class
              // doc for why the two must never be conflated.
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

/// The live current inventory value summary, or `null` when the Kitchen
/// inventory has not loaded (yet, or at all) — a pure, independently-
/// testable function so the "unknown vs. a real zero" distinction can be
/// verified without pumping a widget. A `KitchenData` with a genuinely
/// empty `items` list correctly returns a real, complete `0.0` here —
/// that IS a real, loaded fact (Savvy's UNKNOWN != TRUE ZERO rule cuts
/// both ways).
///
/// SPEC-022A.3: returns the truth-aware [InventoryValueSummary] rather
/// than a bare `double` — an UNKNOWN/LEGACY item's compatibility price is
/// never folded into this figure as if it were confirmed money (see that
/// class's doc).
InventoryValueSummary? liveInventoryValueFromKitchen(KitchenData? kitchen) {
  if (kitchen == null) return null;
  return InventoryValueSummary.fromItems(kitchen.items);
}

/// The exact legend copy for [BudgetInventoryChartCard]'s inventory dot —
/// "Vorrat X €" when every loaded item's price is known, "Vorrat ≥ X €"
/// when some are not (never presented as if it were the exact total).
String _inventoryLegendLabel(InventoryValueSummary? summary) {
  if (summary == null) return 'Vorrat wird geladen…';
  final amount = summary.confirmedValue.toStringAsFixed(0);
  return summary.complete ? 'Vorrat $amount €' : 'Vorrat ≥ $amount €';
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
              colors: [Color(0xFF2A174D), Color(0xFF5B21B6), Color(0xFF3A2166)],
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

/// Smart footer, bottom-left: the CURRENT remaining monthly budget — a
/// present-moment fact (`FinanceStatus.remaining`), never a historical
/// point. Kept visually and textually separate from the 7-day spending
/// chart above it (see `BudgetInventoryChartCard`'s class doc).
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
          'BUDGET ÜBRIG (JETZT)',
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
    // Identity correction: `debtor`/`creditor` are real display names, never
    // the literal string "du" — a member could legitimately be named "Du".
    // `netBalanceFor` is the single canonical ID-based definition of
    // "personal net balance" (see its doc comment in finance_models.dart)
    // and already contributes exactly 0 for a settlement between two OTHER
    // members, so this badge and `WgLedgerCard` can never disagree.
    final net = netBalanceFor(
      overview.ledgerStatus.currentMemberId,
      overview.openLedger,
    );

    final settled = overview.openLedger.isEmpty || net == 0;
    final Color accent =
        settled
            ? AppColors.textMuted
            : net > 0
            ? AppColors.success
            : AppColors.warning;
    final String text =
        settled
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
        boxShadow:
            settled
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
// Series model — real backend history only, no reconstruction
// ---------------------------------------------------------------------------

/// The real, backend-reported daily spending series for the last 7 days
/// (today inclusive). Historical truth only: every point is exactly what
/// `EfficiencyOut.spendingLast7Days` returned — never combined with, or
/// derived from, `FinanceStatus.budget`/`.remaining`. Those are CURRENT
/// facts that can change independently of history (the backend keeps no
/// historical budget snapshot), so no arithmetic ever mixes them with this
/// series — see `BudgetInventoryChartCard`'s class doc for the full
/// P1-D analysis of why the previous "reconstructed remaining budget"
/// design was not actually historical truth.
class SpendingSeries {
  const SpendingSeries({required this.days});

  /// One entry per real backend day, in the exact order/dates
  /// `spendingLast7Days` returned them (oldest to newest). A day with a
  /// real backend total of exactly `0` is a TRUE ZERO — `_spending_last_7_days`
  /// is zero-filled for a day with no expenses, never omitted — and is kept
  /// as a real, plotted zero point, never treated as "missing" or skipped.
  final List<SpendingDay> days;

  /// The plotted values only, same order as [days]. No synthetic baseline
  /// point is ever added — every plotted point is one of the backend's own
  /// real days, nothing else.
  List<double> get amounts => days.map((d) => d.total).toList(growable: false);

  /// Change-detection key — any tick of the underlying live data restarts
  /// the tracing animation.
  String get signature => days
      .map((d) => '${d.date.toIso8601String()}:${d.total.toStringAsFixed(2)}')
      .join(',');

  /// Builds the series directly from the backend's own field — no
  /// arithmetic, no reconstruction, and (deliberately) no `FinanceOverview`
  /// parameter at all, so this constructor cannot even be tempted to read
  /// the current budget/remaining state. See the class doc.
  factory SpendingSeries.fromDays(List<SpendingDay> days) =>
      SpendingSeries(days: days);
}

// ---------------------------------------------------------------------------
// The animated tracing chart
// ---------------------------------------------------------------------------

class _TracingChart extends StatefulWidget {
  const _TracingChart({required this.series});

  final SpendingSeries series;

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
      builder:
          (context, _) => CustomPaint(
            painter: _SpendingCurvePainter(
              series: widget.series,
              progress: _trace.value,
            ),
            size: Size.infinite,
          ),
    );
  }
}

/// Draws the real 7-day spending series as a traced line + gradient fill.
/// P1-D correction: this used to draw a reconstructed "remaining budget"
/// step function (and, before that, an invented inventory spline) — see
/// `SpendingSeries`'s doc comment. Only the real, unmodified daily spend
/// values are drawn now.
class _SpendingCurvePainter extends CustomPainter {
  const _SpendingCurvePainter({required this.series, required this.progress});

  final SpendingSeries series;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final amounts = series.amounts;
    if (amounts.length < 2 || size.width <= 0) {
      return;
    }

    _Scale scaleFor(List<double> values) {
      var lo = values.first;
      var hi = values.first;
      for (final v in values) {
        lo = math.min(lo, v);
        hi = math.max(hi, v);
      }
      // A genuinely flat series must sit mid-height, not on an edge.
      // Spending is never negative, so the low bound is clamped at 0 —
      // a flat zero week reads as "no spend" at the baseline, not as a
      // meaningless mid-air line.
      if ((hi - lo).abs() < 0.005) {
        final pad = math.max(1.0, hi.abs() * 0.1);
        lo = math.max(0, lo - pad);
        hi += pad;
      } else {
        final pad = (hi - lo) * 0.12;
        lo = math.max(0, lo - pad);
        hi += pad;
      }
      return _Scale(lo, hi);
    }

    final scale = scaleFor(amounts);

    double mapX(int index, int count) =>
        count <= 1 ? 0 : index / (count - 1) * size.width;
    double mapY(double value, _Scale s) =>
        size.height - ((value - s.lo) / s.span) * size.height;

    _paintGrid(canvas, size);

    final path =
        Path()..moveTo(mapX(0, amounts.length), mapY(amounts[0], scale));
    for (var i = 1; i < amounts.length; i++) {
      path.lineTo(mapX(i, amounts.length), mapY(amounts[i], scale));
    }

    _paintTracedFill(
      canvas: canvas,
      size: size,
      path: path,
      color: AppColors.primaryAccent,
    );
    _paintTracedLine(
      canvas: canvas,
      path: path,
      color: AppColors.primaryAccent,
      strokeWidth: 2.2,
    );
  }

  /// Decorative baseline grid. It carries no euro value — the legend and
  /// footer state the real figures exactly.
  void _paintGrid(Canvas canvas, Size size) {
    final grid =
        Paint()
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

    final glow =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: 0.30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawPath(traced.path, glow);

    final core =
        Paint()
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

  /// Gradient area fill under the traced portion of the line.
  void _paintTracedFill({
    required Canvas canvas,
    required Size size,
    required Path path,
    required Color color,
  }) {
    final traced = _extract(path, progress);
    if (traced == null) return;

    final fillPath =
        Path.from(traced.path)
          ..lineTo(traced.head.dx, size.height)
          ..lineTo(0, size.height)
          ..close();

    final fill =
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
            color.withValues(alpha: 0.20 * progress),
            color.withValues(alpha: 0.0),
          ]);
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

  @override
  bool shouldRepaint(covariant _SpendingCurvePainter old) =>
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

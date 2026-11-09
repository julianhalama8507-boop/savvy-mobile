import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/navigation.dart';
import '../../../../core/design/motion.dart';
import '../../../../core/design/world_palette.dart';
import '../../../../core/theme/app_colors.dart';
import '../state/northstar_meal_controller.dart';

const List<String> _weekdaysShort = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
const List<String> _weekdaysLong = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// Short weekday of a `YYYY-MM-DD` date ("Mo"), or `null` if malformed.
String? mealWeekdayShort(String iso) {
  final date = parseMealDate(iso);
  return date == null ? null : _weekdaysShort[date.weekday - 1];
}

/// "Fr 9.10." - a compact human date; the raw string if it is malformed.
String mealShortDate(String iso) {
  final date = parseMealDate(iso);
  if (date == null) return iso;
  return '${_weekdaysShort[date.weekday - 1]} ${date.day}.${date.month}.';
}

/// What a screen reader says for one day of the selector.
String mealDateSemantics(String iso, {required String today}) {
  final date = parseMealDate(iso);
  if (date == null) return iso;
  final spoken =
      '${_weekdaysLong[date.weekday - 1]} ${date.day}.${date.month}.';
  return iso == today ? 'Heute, $spoken' : spoken;
}

/// How many day pills the strip shows: today plus four following days (B4-07).
/// This is a VISIBILITY limit only. The planning horizon (`mealHorizonDates`,
/// backend `FUTURE_PLAN_DAYS`) is unchanged and no plan is ever deleted.
const int mealVisibleDayCount = 5;

/// The date selector of the root screen: today and the next four days, one
/// strip (no horizontal scrolling) directly beneath the POLAWARE header.
///
/// Riverpod owns the selection (`northstarMealControllerProvider`): this
/// widget keeps no date of its own. "Today" is the server's business day as
/// soon as it is known. Picking a day shows that day's meals on the Food card
/// (and brings the Food card to the front) - a future day is a plan preview.
class MealDateStrip extends ConsumerStatefulWidget {
  const MealDateStrip({super.key});

  @override
  ConsumerState<MealDateStrip> createState() => _MealDateStripState();
}

class _MealDateStripState extends ConsumerState<MealDateStrip>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app may have been in the background across midnight: ask the server
    // for the business day again (one idempotent call).
    if (state == AppLifecycleState.resumed && mounted) {
      ref.read(northstarMealControllerProvider.notifier).syncHorizon();
    }
  }

  void _select(String date) {
    final controller = ref.read(northstarMealControllerProvider.notifier);
    if (ref.read(northstarMealControllerProvider).date == date) return;
    HapticFeedback.selectionClick();
    controller.selectDate(date);
    // The selection is about the Food card: bring it to the front.
    if (ref.read(selectedTabProvider) != SavvyTab.dashboard) {
      ref.read(selectedTabProvider.notifier).select(SavvyTab.dashboard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (today, selected, busy) = ref.watch(
      northstarMealControllerProvider.select((s) => (s.today, s.date, s.busy)),
    );
    final horizon = mealHorizonDates(today);
    final dates = horizon.take(mealVisibleDayCount).toList();
    // A selection beyond the visible days (still inside the planning horizon)
    // stays reachable: it replaces the last pill instead of vanishing.
    if (!dates.contains(selected) && horizon.contains(selected)) {
      dates[dates.length - 1] = selected;
    }
    // Fixed role in the layout, like the header above it: large accessibility
    // sizes are capped so the strip never grows into the card.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);

    return Semantics(
      container: true,
      label: 'Tag auswählen',
      child: SizedBox(
        key: const Key('meal-date-strip'),
        height: 56,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final date in dates)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: _DatePill(
                        date: date,
                        today: today,
                        selected: date == selected,
                        enabled: !busy,
                        scaler: scaler,
                        onTap: () => _select(date),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DatePill extends StatelessWidget {
  const _DatePill({
    required this.date,
    required this.today,
    required this.selected,
    required this.enabled,
    required this.scaler,
    required this.onTap,
  });

  final String date;
  final String today;
  final bool selected;
  final bool enabled;
  final TextScaler scaler;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = SavvyWorld.dashboard.accent;
    final parsed = parseMealDate(date);
    final isToday = date == today;
    final top = isToday ? 'Heute' : (mealWeekdayShort(date) ?? '');
    final bottom = parsed == null ? date : '${parsed.day}.${parsed.month}.';
    final foreground = selected ? AppColors.background : AppColors.textPrimary;

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: mealDateSemantics(date, today: today),
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: InkWell(
        key: Key('meal-date-$date'),
        borderRadius: BorderRadius.circular(16),
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: reduceMotion ? Duration.zero : Motion.fast,
          curve: Motion.standardCurve,
          constraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 48,
            maxHeight: 48,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? accent : AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color:
                  selected
                      ? accent
                      : (isToday
                          ? accent.withValues(alpha: 0.55)
                          : AppColors.border),
            ),
          ),
          // Scale-down only: at the capped text scale the two lines still fit
          // the pill; they are never clipped and never overflow it.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  top,
                  maxLines: 1,
                  textScaler: scaler,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.15,
                    letterSpacing: 0.3,
                    fontWeight: FontWeight.w700,
                    color:
                        selected
                            ? foreground
                            : (isToday ? accent : AppColors.textMuted),
                  ),
                ),
                Text(
                  bottom,
                  maxLines: 1,
                  textScaler: scaler,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.15,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

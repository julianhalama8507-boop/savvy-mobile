import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/world_shell.dart';
import '../../core/design/animation_system.dart';
import '../../core/design/spacing.dart';
import '../../core/design/world_palette.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/async_view.dart';
import '../../core/widgets/world_hero.dart';
import '../today/models/today_models.dart';
import '../today/state/today_controller.dart';
import 'models/calories_models.dart';
import 'state/calories_controller.dart';
import 'widgets/calorie_log_list.dart';
import 'widgets/food_search_sheet.dart';
import 'widgets/macro_progress_group.dart';
import 'widgets/ai_log_sheet.dart';
import 'widgets/scan_log_sheet.dart';

/// SPEC-011B Phase 1 — the Nutrition/Calories world.
///
/// Promoted from a Dashboard-only hero to a real, fifth pager world (green
/// world identity, already reserved in [SavvyWorld.nutrition]).
///
/// HARD RULE: the calorie/macro progress here comes from the *same*
/// `MacroSummary` the Dashboard's macro donut reads (`todayControllerProvider`
/// / `GET /today/{workspace_id}`) — this screen never computes its own
/// daily total. [CaloriesLogController] only supplies the separate list of
/// individual log rows underneath.
class CaloriesScreen extends ConsumerWidget {
  const CaloriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayControllerProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Ernährung'),
        actions: [
          IconButton(
            tooltip: 'Barcode scannen',
            icon: const Icon(Icons.qr_code_scanner_rounded),
            onPressed: () => showScanLogSheet(context),
          ),
          IconButton(
            tooltip: 'Per Sprache loggen',
            icon: const Icon(Icons.mic_none_rounded),
            onPressed: () => showAiLogSheet(context),
          ),
          IconButton(
            tooltip: 'Per Text loggen',
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            onPressed: () => showAiLogSheet(context),
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: BoxDecoration(
          gradient: AppColors.accentGradient,
          borderRadius: Corners.cardRadius,
          boxShadow: Elevations.soft(AppColors.accent),
        ),
        child: FloatingActionButton.extended(
          heroTag: 'add-calorie-log',
          // SPEC-015C: the primary path is now real-food search (manual
          // entry remains one tap away — see the "Manuell eintragen" action
          // inside the search sheet itself).
          onPressed: () => showFoodSearchSheet(context),
          backgroundColor: Colors.transparent,
          elevation: 0,
          icon: const Icon(Icons.add_rounded, color: Colors.white),
          label: const Text('Food hinzufügen'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: AsyncView<TodayResponse>(
          value: today,
          onRetry: () => ref.read(todayControllerProvider.notifier).refresh(),
          builder: (context, data) => WorldRefresh(
            world: SavvyWorld.nutrition,
            onRefresh: () async {
              await Future.wait<void>([
                ref.read(todayControllerProvider.notifier).refresh(),
                ref.read(caloriesLogControllerProvider.notifier).refresh(),
              ]);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                  Spacing.pageGutter, Spacing.sm, Spacing.pageGutter, 96),
              children: [
                _NutritionHero(macros: data.macros),
                const SizedBox(height: Spacing.xl),
                Text('HEUTE GELOGGT', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: Spacing.md),
                const _LogListSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NutritionHero extends StatelessWidget {
  const _NutritionHero({required this.macros});

  final MacroSummary macros;

  @override
  Widget build(BuildContext context) {
    return WorldHero(
      world: SavvyWorld.nutrition,
      eyebrow: 'Kalorien heute',
      metric: '${macros.total.toStringAsFixed(0)} kcal',
      caption: macros.over
          ? '${(-macros.remaining).toStringAsFixed(0)} kcal über dem Ziel'
          : '${macros.remaining.toStringAsFixed(0)} kcal übrig von ${macros.goal}',
      metricColor: macros.over ? AppColors.error : null,
      icon: Icons.local_fire_department_rounded,
      child: MacroProgressGroup(macros: macros),
    );
  }
}

/// Isolated so the async log list only rebuilds this section, not the whole
/// screen (which also watches the canonical Today aggregate).
class _LogListSection extends ConsumerWidget {
  const _LogListSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logs = ref.watch(caloriesLogControllerProvider);

    return AppearFadeSlide(
      child: AsyncView<List<CalorieLogEntry>>(
        value: logs,
        onRetry: () =>
            ref.read(caloriesLogControllerProvider.notifier).refresh(),
        builder: (context, entries) => CalorieLogList(entries: entries),
      ),
    );
  }
}

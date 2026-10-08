import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_colors.dart';
import '../features/capture/capture_zone.dart';
import '../features/finance/finance_world_card.dart';
import '../features/finance/state/finance_controller.dart';
import '../features/meals/northstar/widgets/food_world_card.dart';
import '../features/meals/northstar/widgets/meal_date_strip.dart';
import '../features/shopping/shopping_world_card.dart';
import '../features/undo/undo_button.dart';
import 'global_header.dart';
import 'navigation.dart';
import 'world_card_pager.dart';

/// The POLAWARE root screen: ONE Scaffold with
///
///  * a persistent [GlobalHeader] (POLAWARE · date · Settings gear),
///  * the [MealDateStrip] (today and the next five days),
///  * the reserved [UndoSlot] (the red X of the last reversible action),
///  * ONE large World Card whose content swipes between FOOD, SHOPPING and
///    FINANCE ([WorldCardPager]) with an accent glow behind it,
///  * the reserved [VoiceFeedbackBand] and the floating [CaptureZone]
///    (product capture · hold-to-record mic · receipt capture).
///
/// There is no bottom navigation bar and no edge-to-edge root pages: the CARD
/// swipes, the root screen does not. Under Reduce Motion the card does not
/// slide at all (a horizontal gesture still selects the neighbouring world,
/// with a short crossfade).
///
/// [selectedTabProvider] stays the single source of truth for the active World
/// Card: programmatic callers keep working, this shell hands the selection to
/// the pager and writes back when the user swipes. Each card is kept alive, so
/// a card never loses its local state.
class RootShell extends ConsumerStatefulWidget {
  const RootShell({super.key});

  @override
  ConsumerState<RootShell> createState() => _RootShellState();
}

class _RootShellState extends ConsumerState<RootShell> {
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageController(
      initialPage: ref.read(selectedTabProvider).index,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onSelected(int index) {
    final tab = SavvyTab.values[index];
    if (ref.read(selectedTabProvider) != tab) {
      ref.read(selectedTabProvider.notifier).select(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Refreshes Finance once each time its card becomes active again.
    ref.watch(financeActivationRefreshProvider);

    final tab = ref.watch(selectedTabProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: WorldCardGlow(
              controller: _controller,
              currentIndex: tab.index,
              reduceMotion: reduceMotion,
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                const GlobalHeader(),
                const MealDateStrip(),
                const UndoSlot(),
                Expanded(
                  child: WorldCardPager(
                    controller: _controller,
                    selectedIndex: tab.index,
                    onSelected: _onSelected,
                    pages: const [
                      FoodWorldCard(),
                      ShoppingWorldCard(),
                      FinanceWorldCard(),
                    ],
                  ),
                ),
                const VoiceFeedbackBand(),
                const CaptureZone(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

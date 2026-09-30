import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/calories/calories_screen.dart';
import '../features/finance/finance_screen.dart';
import '../features/finance/state/finance_controller.dart';
import '../features/kitchen/kitchen_screen.dart';
import '../features/shopping/shopping_screen.dart';
import '../features/today/today_screen.dart';
import 'navigation.dart';
import 'world_shell.dart';

/// Root scaffold (SPEC-010, extended SPEC-011B Phase 1) — the five world
/// screens on one physical, swipeable surface.
///
/// A [PageView] replaces the old tap-only [IndexedStack] while preserving
/// every existing contract:
///
///  * [selectedTabProvider] is still the single source of truth for the active
///    world. Tapping the navigation bar or a Today status tile writes to it as
///    before; this shell simply *reacts* to it by animating the pager, and
///    writes back to it when the user swipes. No provider, controller or
///    business rule changed.
///  * Each page is kept alive (see `_KeepAlivePage` in [WorldShell]), so a
///    world never loses its local state across a swipe — the same guarantee
///    the `IndexedStack` gave.
///
/// The admin / dev entry point that used to float over every world (including
/// the Dashboard) is gone from here: per SPEC-010 Objective 1 it now lives
/// only inside the Finance world.
class RootShell extends ConsumerStatefulWidget {
  const RootShell({super.key});

  @override
  ConsumerState<RootShell> createState() => _RootShellState();
}

class _RootShellState extends ConsumerState<RootShell> {
  late final PageController _controller;

  static const List<WorldDestination> _destinations = [
    WorldDestination(
      icon: Icons.today_outlined,
      selectedIcon: Icons.today_rounded,
      label: 'Heute',
    ),
    WorldDestination(
      icon: Icons.local_fire_department_outlined,
      selectedIcon: Icons.local_fire_department_rounded,
      label: 'Ernährung',
    ),
    WorldDestination(
      icon: Icons.kitchen_outlined,
      selectedIcon: Icons.kitchen_rounded,
      label: 'Küche',
    ),
    WorldDestination(
      icon: Icons.shopping_cart_outlined,
      selectedIcon: Icons.shopping_cart_rounded,
      label: 'Einkauf',
    ),
    WorldDestination(
      icon: Icons.account_balance_wallet_outlined,
      selectedIcon: Icons.account_balance_wallet_rounded,
      label: 'Finanzen',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _controller =
        PageController(initialPage: ref.read(selectedTabProvider).index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onSelect(int index) {
    // Route selection through the existing notifier so tile-jumps and taps
    // share one path; the listener below performs the animated page move.
    ref.read(selectedTabProvider.notifier).select(SavvyTab.values[index]);
  }

  void _onPageChanged(int index) {
    final tab = SavvyTab.values[index];
    if (ref.read(selectedTabProvider) != tab) {
      ref.read(selectedTabProvider.notifier).select(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    // React to programmatic tab changes (status-tile jumps, nav taps): glide
    // the pager to the requested world if it is not already there.
    ref.listen<SavvyTab>(selectedTabProvider, (previous, next) {
      if (!_controller.hasClients) return;
      final current = _controller.page?.round() ?? _controller.initialPage;
      if (current != next.index) {
        animateToWorld(_controller, next.index);
      }
    });

    // Refreshes Finance once each time its world becomes active again.
    ref.watch(financeActivationRefreshProvider);

    final tab = ref.watch(selectedTabProvider);

    return WorldShell(
      controller: _controller,
      currentIndex: tab.index,
      onPageChanged: _onPageChanged,
      onSelect: _onSelect,
      destinations: _destinations,
      pages: const [
        TodayScreen(),
        CaloriesScreen(),
        KitchenScreen(),
        ShoppingScreen(),
        FinanceScreen(),
      ],
    );
  }
}

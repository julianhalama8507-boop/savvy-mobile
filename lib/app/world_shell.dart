import 'package:flutter/material.dart';

import '../core/design/animation_system.dart';
import '../core/design/motion.dart';
import '../core/design/spacing.dart';
import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';

/// SPEC-010 · Swipe Experience 2.0 + Navigation Polish (Objectives 3 & 7).
///
/// The shell that turns four independent world screens into one physical,
/// swipeable surface. As the pager moves, three things interpolate together —
/// never a hard switch:
///
/// * the **background** accent wash,
/// * the **navigation** accent and selection highlight,
/// * (implicitly) the **hero** accents of each world as it scrolls into view.
///
/// Everything is driven off a single [PageController] listenable, so the
/// per-frame rebuild surface during a swipe is tiny (one background layer plus
/// a four-item nav bar) and the heavy page content is never rebuilt.

/// Reads a safe fractional page position from the controller.
double _pageValue(PageController controller, int fallback) {
  if (controller.hasClients && controller.position.haveDimensions) {
    return controller.page ?? fallback.toDouble();
  }
  return fallback.toDouble();
}

/// One destination in the world navigation bar.
class WorldDestination {
  const WorldDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// The interpolating background layer behind the pager.
class _WorldBackground extends StatelessWidget {
  const _WorldBackground({required this.controller, required this.currentIndex});

  final PageController controller;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final page = _pageValue(controller, currentIndex);
        final wash = SavvyWorldPalette.washForPage(page);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.alphaBlend(wash, AppColors.background),
                AppColors.background,
                AppColors.background,
              ],
              stops: const [0.0, 0.42, 1.0],
            ),
          ),
        );
      },
    );
  }
}

/// Keeps every page alive across swipes so no world loses its local state —
/// matching the previous `IndexedStack` behaviour exactly (no regression).
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The full swipe shell: background + pager + world navigation bar.
class WorldShell extends StatelessWidget {
  const WorldShell({
    super.key,
    required this.controller,
    required this.currentIndex,
    required this.onPageChanged,
    required this.onSelect,
    required this.pages,
    required this.destinations,
    this.bottomDock,
  });

  /// Optional presentational slot rendered directly above the nav bar
  /// (the universal command launcher). The shell knows nothing about it.
  final Widget? bottomDock;

  final PageController controller;
  final int currentIndex;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onSelect;
  final List<Widget> pages;
  final List<WorldDestination> destinations;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: _WorldBackground(
            controller: controller,
            currentIndex: currentIndex,
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: PageView(
            controller: controller,
            onPageChanged: onPageChanged,
            children: [
              for (final page in pages) _KeepAlivePage(child: page),
            ],
          ),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (bottomDock != null) bottomDock!,
              WorldNavBar(
                controller: controller,
                currentIndex: currentIndex,
                destinations: destinations,
                onSelect: onSelect,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// SPEC-010 · The world-aware bottom navigation.
///
/// Not a static bar: its accent and selection highlight interpolate with the
/// pager, so navigation is part of the transition. During a swipe the outgoing
/// item's highlight fades as the incoming item's grows, both tinted by the
/// live inter-world accent.
class WorldNavBar extends StatelessWidget {
  const WorldNavBar({
    super.key,
    required this.controller,
    required this.currentIndex,
    required this.destinations,
    required this.onSelect,
  });

  final PageController controller;
  final int currentIndex;
  final List<WorldDestination> destinations;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final page = _pageValue(controller, currentIndex);
              final accent = SavvyWorldPalette.accentForPage(page);
              return Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      child: _NavItem(
                        destination: destinations[i],
                        // Highlight strength peaks on the active item and
                        // crossfades smoothly to its neighbour mid-swipe.
                        strength: (1 - (page - i).abs()).clamp(0.0, 1.0),
                        accent: accent,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.strength,
    required this.accent,
    required this.onTap,
  });

  final WorldDestination destination;
  final double strength;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(AppColors.textMuted, accent, strength)!;
    final scale = 1 + 0.06 * strength;

    return PressableScale(
      onTap: onTap,
      pressedScale: 0.9,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: scale,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Spacing.lg,
                  vertical: Spacing.xs,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16 * strength),
                  borderRadius: Corners.pillRadius,
                ),
                // Cross-fade outlined → filled as the item becomes active.
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(destination.icon, size: 24, color: color),
                    Opacity(
                      opacity: strength,
                      child: Icon(destination.selectedIcon,
                          size: 24, color: color),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Spacing.xxs),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // The nav bar has a fixed height: cap the user's text scale so
              // large accessibility sizes cannot overflow it.
              textScaler:
                  MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
              style: TextStyle(
                fontSize: 11,
                fontWeight:
                    strength > 0.5 ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A shared world-tinted refresh indicator wrapper, so pull-to-refresh shows
/// the world's accent instead of a generic colour. Kept here as the shell owns
/// the world-accent language.
class WorldRefresh extends StatelessWidget {
  const WorldRefresh({
    super.key,
    required this.world,
    required this.onRefresh,
    required this.child,
  });

  final SavvyWorld world;
  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: world.accent,
      backgroundColor: AppColors.surfaceElevated,
      onRefresh: onRefresh,
      child: child,
    );
  }
}

/// Shared world transition timing for programmatic page moves.
///
/// With [reduceMotion] the pager jumps instead of gliding.
void animateToWorld(PageController controller, int index,
    {bool reduceMotion = false}) {
  if (!controller.hasClients) return;
  if (reduceMotion) {
    controller.jumpToPage(index);
    return;
  }
  controller.animateToPage(
    index,
    duration: Motion.world,
    curve: Motion.emphasizedCurve,
  );
}

import 'package:flutter/material.dart';

import '../core/design/animation_system.dart';
import '../core/design/motion.dart';
import '../core/design/spacing.dart';
import '../core/design/world_motion.dart';
import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';

/// SPEC-010 · Swipe Experience 2.0 + Navigation Polish (Objectives 3 & 7).
///
/// The shell that turns the three root world screens (Dashboard, Shopping,
/// Finance) into one physical, swipeable surface. As the pager moves, these
/// things interpolate together — never a hard switch:
///
/// * the **background** atmosphere (a soft accent glow that drifts with the
///   finger),
/// * a very subtle **depth** treatment of the pages (scale + counter-parallax),
/// * the **navigation** accent, selection highlight and moving indicator.
///
/// Everything is driven off a single [PageController] listenable, so the
/// per-frame rebuild surface during a swipe is tiny (the background layer, a
/// transform per page that reuses its cached child, and the three-item nav
/// bar). Heavy page content is never rebuilt, and nothing here mutates a
/// provider.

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
///
/// Phase 6 atmosphere: the dark base, one soft radial accent glow near the top
/// and a much weaker secondary glow low on the opposite side — plain gradients
/// (no blur filters, no loops). Colour and glow position are functions of the
/// live fractional page; under reduced motion the glow stays put and only the
/// colour follows the user's own drag.
class _WorldBackground extends StatelessWidget {
  const _WorldBackground({
    required this.controller,
    required this.currentIndex,
    required this.pageCount,
    required this.reduceMotion,
  });

  final PageController controller;
  final int currentIndex;
  final int pageCount;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final page = _pageValue(controller, currentIndex);
          final accent = SavvyWorldPalette.accentForPage(page);
          final gx =
              reduceMotion ? 0.0 : WorldMotion.glowAlignmentX(page, pageCount);
          return Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: AppColors.background),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(gx, -1.15),
                    radius: 1.05,
                    colors: [
                      accent.withValues(alpha: 0.24),
                      accent.withValues(alpha: 0.08),
                      accent.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(-gx, 1.2),
                    radius: 1.2,
                    colors: [
                      accent.withValues(alpha: 0.06),
                      accent.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Phase 6 depth: a barely perceptible scale + counter-parallax of each page
/// derived from the live fractional page. The page's [child] is built once and
/// reused by the [AnimatedBuilder], so a swipe never rebuilds page content.
/// Always wrapped (identity when settled or when [enabled] is false) so the
/// child's element — and its keep-alive state — never changes parent type.
class _WorldDepth extends StatelessWidget {
  const _WorldDepth({
    required this.controller,
    required this.index,
    required this.currentIndex,
    required this.enabled,
    required this.child,
  });

  final PageController controller;
  final int index;
  final int currentIndex;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final page =
            enabled ? _pageValue(controller, currentIndex) : index.toDouble();
        return Transform(
          alignment: Alignment.center,
          transform: WorldMotion.depthTransform(page, index),
          child: child,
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
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Stack(
      children: [
        Positioned.fill(
          child: _WorldBackground(
            controller: controller,
            currentIndex: currentIndex,
            pageCount: pages.length,
            reduceMotion: reduceMotion,
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: PageView(
            controller: controller,
            onPageChanged: onPageChanged,
            children: [
              for (var i = 0; i < pages.length; i++)
                _WorldDepth(
                  controller: controller,
                  index: i,
                  currentIndex: currentIndex,
                  enabled: !reduceMotion,
                  child: _KeepAlivePage(child: pages[i]),
                ),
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

const double _navIndicatorWidth = 28;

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
              return LayoutBuilder(
                builder: (context, box) {
                  // The moving selection anchor tracks the FRACTIONAL page, so
                  // it glides with the finger and never snaps on settlement.
                  final cx = WorldMotion.navIndicatorCenter(
                    page,
                    destinations.length,
                    box.maxWidth,
                  );
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: Row(
                          children: [
                            for (var i = 0; i < destinations.length; i++)
                              Expanded(
                                child: _NavItem(
                                  destination: destinations[i],
                                  // Highlight strength peaks on the active
                                  // item and crossfades smoothly to its
                                  // neighbour mid-swipe.
                                  strength:
                                      (1 - (page - i).abs()).clamp(0.0, 1.0),
                                  accent: accent,
                                  onTap: () => onSelect(i),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: cx - _navIndicatorWidth / 2,
                        top: 0,
                        width: _navIndicatorWidth,
                        height: 3,
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: DecoratedBox(
                              key: const Key('world-nav-indicator'),
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(3),
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.5),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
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

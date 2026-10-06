import 'package:flutter/material.dart';

import '../core/design/motion.dart';
import '../core/design/world_motion.dart';
import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';

/// Reads a safe fractional page position from the controller.
double worldPageValue(PageController controller, int fallback) {
  if (controller.hasClients && controller.position.haveDimensions) {
    return controller.page ?? fallback.toDouble();
  }
  return fallback.toDouble();
}

/// Shared by the glow: the accent glow BEHIND the central World Card.
RadialGradient _glowGradient(Color accent) => RadialGradient(
  center: const Alignment(0, 0.1),
  radius: 0.95,
  colors: [
    accent.withValues(alpha: WorldCardGlow.peakAlpha),
    accent.withValues(alpha: 0.12),
    accent.withValues(alpha: 0.0),
  ],
  stops: const [0.0, 0.5, 1.0],
);

/// The ambient layer of the root screen: the dark base plus ONE accent glow
/// sitting BEHIND the central World Card.
///
/// With a [controller] (normal motion) the colour interpolates with the live
/// fractional page, so the surface's accent changes with the finger. Without
/// one (Reduce Motion) the accent crossfades between the three world accents
/// over a short, non-spatial colour transition.
///
/// Plain gradients only (no blur filters, no loops); repaint-isolated.
class WorldCardGlow extends StatelessWidget {
  const WorldCardGlow({
    super.key,
    required this.currentIndex,
    this.controller,
    this.reduceMotion = false,
  });

  final PageController? controller;
  final int currentIndex;
  final bool reduceMotion;

  /// Build 1 peaked at 0.24; the card glow is slightly stronger.
  static const double peakAlpha = 0.34;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: AppColors.background),
          if (controller != null && !reduceMotion)
            AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final page = worldPageValue(controller, currentIndex);
                return DecoratedBox(
                  key: const Key('world-card-glow'),
                  decoration: BoxDecoration(
                    gradient: _glowGradient(
                      SavvyWorldPalette.accentForPage(page),
                    ),
                  ),
                );
              },
            )
          else
            TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                end: SavvyWorldPalette.accentForPage(currentIndex.toDouble()),
              ),
              duration: reduceMotion ? Motion.instant : Motion.standard,
              builder:
                  (context, accent, _) => DecoratedBox(
                    key: const Key('world-card-glow'),
                    decoration: BoxDecoration(
                      gradient: _glowGradient(
                        accent ??
                            SavvyWorldPalette.accentForPage(
                              currentIndex.toDouble(),
                            ),
                      ),
                    ),
                  ),
            ),
        ],
      ),
    );
  }
}

/// Keeps every World Card alive across swipes so no card loses its local
/// state (selected meal slot, scroll offsets, selection).
class _KeepAliveCard extends StatefulWidget {
  const _KeepAliveCard({required this.child});

  final Widget child;

  @override
  State<_KeepAliveCard> createState() => _KeepAliveCardState();
}

class _KeepAliveCardState extends State<_KeepAliveCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The horizontal pager whose children are World Card BODIES.
///
/// The surrounding root screen never moves; only these cards do.
///
/// * **Normal motion** — a [PageView]: each card gets a restrained Y-rotation,
///   depth scale and parallax derived from the live fractional page (see
///   [WorldMotion.cardTransform]). The card body is built once and reused by
///   the [AnimatedBuilder], so a swipe never rebuilds domain content.
/// * **Reduce Motion** — NO [PageView] at all, so nothing can physically slide:
///   a horizontal drag is recognised as a *gesture* (distance or fling) that
///   selects the neighbouring world, and the cards swap with a short
///   crossfade (no 3D, no parallax, no scale, no translation). Programmatic
///   selection follows exactly the same semantics.
///
/// The selected world is owned by the caller ([selectedIndex] /
/// [onSelected]); the caller also owns the [controller] (the glow layer reads
/// the same one) and this widget keeps it in sync with the selection.
class WorldCardPager extends StatefulWidget {
  const WorldCardPager({
    super.key,
    required this.controller,
    required this.selectedIndex,
    required this.onSelected,
    required this.pages,
  });

  final PageController controller;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<Widget> pages;

  static const EdgeInsets cardMargin = EdgeInsets.fromLTRB(16, 8, 16, 8);

  /// Horizontal travel (logical px) or velocity (px/s) that counts as a swipe
  /// in Reduce Motion mode.
  static const double reducedSwipeDistance = 56;
  static const double reducedSwipeVelocity = 400;

  @override
  State<WorldCardPager> createState() => _WorldCardPagerState();
}

class _WorldCardPagerState extends State<WorldCardPager> {
  double _dragDx = 0;

  @override
  void didUpdateWidget(WorldCardPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = widget.controller;
    if (!controller.hasClients) return;
    if (oldWidget.selectedIndex == widget.selectedIndex) return;
    final current = controller.page?.round() ?? controller.initialPage;
    if (current == widget.selectedIndex) return;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      controller.jumpToPage(widget.selectedIndex);
    } else {
      controller.animateToPage(
        widget.selectedIndex,
        duration: Motion.world,
        curve: Motion.emphasizedCurve,
      );
    }
  }

  void _select(int index) {
    final clamped = index.clamp(0, widget.pages.length - 1);
    if (clamped != widget.selectedIndex) widget.onSelected(clamped);
  }

  void _onReducedDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final travelled = _dragDx;
    _dragDx = 0;
    // Drag left (negative) = next world, drag right = previous world.
    final next =
        travelled <= -WorldCardPager.reducedSwipeDistance ||
        velocity <= -WorldCardPager.reducedSwipeVelocity;
    final previous =
        travelled >= WorldCardPager.reducedSwipeDistance ||
        velocity >= WorldCardPager.reducedSwipeVelocity;
    if (next && !previous) {
      _select(widget.selectedIndex + 1);
    } else if (previous && !next) {
      _select(widget.selectedIndex - 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) return _buildReduced();
    return _buildAnimated(reduceMotion);
  }

  Widget _buildReduced() {
    return GestureDetector(
      key: const Key('world-card-reduced-pager'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _dragDx = 0,
      onHorizontalDragUpdate: (d) => _dragDx += d.delta.dx,
      onHorizontalDragCancel: () => _dragDx = 0,
      onHorizontalDragEnd: _onReducedDragEnd,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.pages.length; i++)
            _CrossfadePage(
              key: ValueKey('world-card-page-$i'),
              selected: i == widget.selectedIndex,
              child: Padding(
                padding: WorldCardPager.cardMargin,
                child: widget.pages[i],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAnimated(bool reduceMotion) {
    final controller = widget.controller;
    return PageView(
      key: const Key('world-card-pager'),
      controller: controller,
      onPageChanged: _select,
      children: [
        for (var i = 0; i < widget.pages.length; i++)
          AnimatedBuilder(
            animation: controller,
            child: RepaintBoundary(
              child: _KeepAliveCard(
                child: Padding(
                  padding: WorldCardPager.cardMargin,
                  child: widget.pages[i],
                ),
              ),
            ),
            builder: (context, child) {
              final page = worldPageValue(controller, widget.selectedIndex);
              return Opacity(
                opacity: WorldMotion.cardOpacity(page, i),
                child: Transform(
                  key: ValueKey('world-card-transform-$i'),
                  alignment: Alignment.center,
                  transform: WorldMotion.cardTransform(
                    page,
                    i,
                    reduceMotion: reduceMotion,
                  ),
                  child: child,
                ),
              );
            },
          ),
      ],
    );
  }
}

/// One card of the Reduce Motion pager. Every card stays mounted (state
/// preserved, like the animated pager's keep-alive) but only the selected one
/// is visible, hit-testable and exposed to accessibility. The swap is a plain
/// opacity crossfade — no spatial movement of any kind.
class _CrossfadePage extends StatelessWidget {
  const _CrossfadePage({
    super.key,
    required this.selected,
    required this.child,
  });

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !selected,
      child: ExcludeSemantics(
        excluding: !selected,
        child: TickerMode(
          enabled: selected,
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: Motion.instant,
            curve: Curves.easeOut,
            child: child,
          ),
        ),
      ),
    );
  }
}

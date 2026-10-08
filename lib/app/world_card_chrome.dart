import 'package:flutter/material.dart';

import '../core/design/motion.dart';
import '../core/design/world_palette.dart';
import '../core/theme/app_colors.dart';
import '../core/widgets/world_surface_card.dart';
import 'nested_navigation.dart';

/// The one large surface every World Card (Food, Shopping, Finance) is drawn
/// on, in both its compact (root pager) and fullscreen (pushed route) form.
///
/// Reuses [WorldSurfaceCard] with the opaque `hero` emphasis, so compact and
/// fullscreen read as the SAME physical card. It also knows where it is on
/// screen ([rectOf]) so the fullscreen route can grow out of exactly this
/// rectangle.
class WorldCardFrame extends StatefulWidget {
  const WorldCardFrame({
    super.key,
    required this.accent,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Color accent;
  final Widget child;
  final EdgeInsetsGeometry padding;

  static const double radius = 24;

  /// The on-screen rectangle (global coordinates) of the compact card that
  /// contains [context], or `null` when there is none / it is not laid out.
  static Rect? rectOf(BuildContext context) {
    final state = context.findAncestorStateOfType<_WorldCardFrameState>();
    final box = state?.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  State<WorldCardFrame> createState() => _WorldCardFrameState();
}

class _WorldCardFrameState extends State<WorldCardFrame> {
  @override
  Widget build(BuildContext context) {
    return WorldSurfaceCard(
      accent: widget.accent,
      emphasis: WorldSurfaceEmphasis.hero,
      padding: widget.padding,
      borderRadius: WorldCardFrame.radius,
      child: widget.child,
    );
  }
}

/// Expand (compact) / collapse (fullscreen) control, upper-right of a card.
/// Icon-only, with a tooltip that doubles as the accessibility label. The two
/// forms use the identical 48 px target in the identical corner.
class WorldCardToggleButton extends StatelessWidget {
  const WorldCardToggleButton({
    super.key,
    required this.expanded,
    required this.onPressed,
  });

  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: expanded ? 'Verkleinern' : 'Vollbild',
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      onPressed: onPressed,
      icon: Icon(
        expanded ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
        size: 22,
        color: AppColors.textPrimary,
      ),
    );
  }
}

/// Card title row: the card's title on the left, the expand/collapse control
/// on the right. The title yields (ellipsis) before the control ever moves.
///
/// ONE title hierarchy for every World Card (Food, Shopping, Finance): the
/// primary text colour in the headline style. The world accent belongs to the
/// card surface, icons and status - never to the title.
class WorldCardHeader extends StatelessWidget {
  const WorldCardHeader({
    super.key,
    required this.title,
    required this.expanded,
    required this.onToggle,
    this.toggleKey,
  });

  final String title;
  final bool expanded;
  final VoidCallback onToggle;
  final Key? toggleKey;

  /// The shared World Card title style.
  static TextStyle? titleStyleOf(BuildContext context) => Theme.of(context)
      .textTheme
      .headlineSmall
      ?.copyWith(fontWeight: FontWeight.w800, color: AppColors.textPrimary);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            key: const Key('world-card-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyleOf(context),
          ),
        ),
        WorldCardToggleButton(
          key: toggleKey,
          expanded: expanded,
          onPressed: onToggle,
        ),
      ],
    );
  }
}

/// A lightweight, stable-geometry loading placeholder for a card body: a few
/// quiet bars instead of a spinner filling the whole card.
class WorldCardSkeleton extends StatelessWidget {
  const WorldCardSkeleton({super.key, required this.label, this.rows = 4});

  /// Spoken to screen-reader users while the content loads.
  final String label;
  final int rows;

  @override
  Widget build(BuildContext context) {
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );

    return Semantics(
      label: label,
      container: true,
      child: ExcludeSemantics(
        child: Column(
          key: const Key('world-card-skeleton'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar(0.6, 24),
            const SizedBox(height: 14),
            for (var i = 0; i < rows; i++) ...[
              bar(i.isEven ? 0.9 : 0.7, 14),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}

/// Inline, human-readable failure with a concrete retry. Never shows a raw
/// exception.
class WorldCardRetry extends StatelessWidget {
  const WorldCardRetry({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Erneut versuchen'),
        ),
      ],
    );
  }
}

/// Route arguments of a World Card fullscreen: the compact card's on-screen
/// rectangle the page grows out of (and shrinks back into).
class WorldCardRouteArgs {
  const WorldCardRouteArgs({this.originRect});

  final Rect? originRect;
}

/// The fullscreen frame's margins inside the safe area (identical for every
/// card, so the expansion always lands on the same rectangle).
const EdgeInsets kWorldCardFullscreenInset = EdgeInsets.fromLTRB(12, 8, 12, 12);

/// Pushes [builder] as the fullscreen form of a World Card.
///
/// The page is not "a new screen sliding in": the SAME card surface (same
/// colour, accent border, glow and corner radius) grows from the compact
/// card's own rectangle to the fullscreen rectangle while the content fades in
/// at its final layout, anchored top-right where the expand icon was - and it
/// shrinks back the same way on pop. System back pops it as usual. Under
/// Reduce Motion there is no spatial growth at all: a plain crossfade.
Future<T?> openWorldCardFullscreen<T>(
  BuildContext context, {
  required String routeName,
  required SavvyWorld world,
  required WidgetBuilder builder,
}) {
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final origin = WorldCardFrame.rectOf(context);
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      settings: RouteSettings(
        name: routeName,
        arguments: WorldCardRouteArgs(originRect: origin),
      ),
      transitionDuration: reduceMotion ? Motion.instant : Motion.emphasized,
      reverseTransitionDuration:
          reduceMotion ? Motion.instant : Motion.standard,
      pageBuilder:
          (context, animation, _) => _WorldCardRouteShell(
            world: world,
            animation: animation,
            child: builder(context),
          ),
      transitionsBuilder: (context, animation, _, child) {
        if (!reduceMotion) return child; // the page animates its own surface
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
    ),
  );
}

/// Fades the world backdrop in underneath the growing card.
class _WorldCardRouteShell extends StatelessWidget {
  const _WorldCardRouteShell({
    required this.world,
    required this.animation,
    required this.child,
  });

  final SavvyWorld world;
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: NestedWorldBackdrop(
            world: world,
            child: const SizedBox.expand(),
          ),
        ),
        child,
      ],
    );
  }
}

/// Standard fullscreen page body: transparent [Scaffold] (so snackbars and a
/// FAB work) and the shared [WorldCardFrame], animated out of the compact
/// card's rectangle. There is deliberately NO AppBar - the card's own header
/// carries the collapse icon in the corner where the expand icon was.
class WorldCardFullscreenPage extends StatelessWidget {
  const WorldCardFullscreenPage({
    super.key,
    required this.accent,
    required this.child,
    this.framePadding = const EdgeInsets.all(18),
    this.floatingActionButton,
  });

  final Color accent;
  final Widget child;
  final EdgeInsetsGeometry framePadding;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final animation = route?.animation ?? kAlwaysCompleteAnimation;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final origin =
        (route?.settings.arguments is WorldCardRouteArgs)
            ? (route!.settings.arguments! as WorldCardRouteArgs).originRect
            : null;
    final safe = MediaQuery.paddingOf(context);
    final resolvedPadding = framePadding.resolve(Directionality.of(context));

    final curved = CurvedAnimation(
      parent: animation,
      curve: Motion.emphasizedCurve,
      reverseCurve: Curves.easeInCubic,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton:
          floatingActionButton == null
              ? null
              : FadeTransition(opacity: animation, child: floatingActionButton),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final inset = kWorldCardFullscreenInset;
            final dest = Rect.fromLTWH(
              inset.left,
              inset.top,
              constraints.maxWidth - inset.horizontal,
              constraints.maxHeight - inset.vertical,
            );
            // The origin is global; the safe area starts at (left, top) of it.
            final from = origin?.shift(Offset(-safe.left, -safe.top));
            // The content is laid out ONCE at its final size and only revealed
            // by the growing frame. That final size is the frame's CONTENT box:
            // destination minus padding AND minus the surface border on both
            // sides. Leaving the border out made the content 2 px wider than
            // its box; anchored top-right, that overflow was clipped away on
            // the LEFT edge of the text.
            const border = 2 * WorldSurfaceCard.borderWidth;
            final innerWidth = (dest.width - resolvedPadding.horizontal - border)
                .clamp(0.0, double.infinity);
            final innerHeight = (dest.height -
                    resolvedPadding.vertical -
                    border)
                .clamp(0.0, double.infinity);

            final content = FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: const Interval(0.35, 1, curve: Curves.easeOut),
              ),
              child: child,
            );

            Widget frame(Rect rect) => Positioned.fromRect(
              rect: rect,
              child: WorldCardFrame(
                accent: accent,
                padding: framePadding,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topRight,
                    minWidth: innerWidth,
                    maxWidth: innerWidth,
                    minHeight: innerHeight,
                    maxHeight: innerHeight,
                    child: content,
                  ),
                ),
              ),
            );

            // No known origin or Reduce Motion: no spatial growth.
            if (from == null || reduceMotion) {
              return Stack(children: [frame(dest)]);
            }
            return AnimatedBuilder(
              animation: curved,
              builder:
                  (context, _) => Stack(
                    children: [frame(Rect.lerp(from, dest, curved.value)!)],
                  ),
            );
          },
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'motion.dart';

/// SPEC-010 · Reusable animation system (Objective 4 + 8 + 10).
///
/// A tiny library of shared, profile-friendly motion primitives. Screens
/// compose these instead of hand-rolling `AnimationController`s, which keeps
/// the movement language uniform and the rebuild surface small.
///
/// Every primitive honours the platform \"reduce motion\" accessibility flag
/// (`MediaQuery.disableAnimations`): when set, the effect degrades to a plain,
/// instant widget — no animation, no wasted frames.

/// A press-to-scale wrapper — the quiet, physical tap feedback used on cards,
/// heroes and navigation items (Apple-Wallet / Linear feel).
///
/// It scales its child down a hair while pressed and springs back on release,
/// driven by a single reused controller. Provide [onTap] to make it tappable;
/// omit it to use the wrapper purely for feedback around an inner button.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final BorderRadius? borderRadius;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale>
    with SingleTickerProviderStateMixin {
  // Created eagerly (not lazily): under reduced motion the controller is never
  // read while the widget lives, and a lazy field would first be created inside
  // dispose(), which looks up an inherited widget on a deactivated element.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Motion.instant,
      lowerBound: 0,
      upperBound: 1,
      value: 0,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _set(bool pressed) {
    if (pressed) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget content = widget.child;

    if (enabled && !reduceMotion) {
      content = AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final scale = 1 - (1 - widget.pressedScale) * _controller.value;
          return Transform.scale(scale: scale, child: child);
        },
        child: widget.child,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: content,
    );
  }
}

/// A one-shot entrance: fade combined with a short upward slide.
///
/// Used for hero sections and list/grid items appearing on a world. An
/// optional [delay] enables a light stagger without a bespoke controller per
/// item; keep staggers small so nothing feels sluggish.
class AppearFadeSlide extends StatefulWidget {
  const AppearFadeSlide({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offset = 10,
    this.duration = Motion.emphasized,
  });

  final Widget child;
  final Duration delay;

  /// Initial vertical offset in logical pixels; animates to zero.
  final double offset;
  final Duration duration;

  @override
  State<AppearFadeSlide> createState() => _AppearFadeSlideState();
}

class _AppearFadeSlideState extends State<AppearFadeSlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: widget.duration);
  late final CurvedAnimation _curved =
      CurvedAnimation(parent: _controller, curve: Motion.emphasizedCurve);

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) return widget.child;

    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final t = _curved.value;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, widget.offset * (1 - t)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// A subtle confirmation pop — a brief scale overshoot that plays whenever
/// [trigger] changes to a new, truthy value. This is the \"exactly one
/// meaningful response per interaction\" primitive behind checkbox and
/// completion confirmations. It never loops.
class PopOnChange extends StatefulWidget {
  const PopOnChange({
    super.key,
    required this.child,
    required this.trigger,
    this.maxScale = 1.12,
  });

  final Widget child;

  /// When this value changes to something new, the pop plays once.
  final Object? trigger;
  final double maxScale;

  @override
  State<PopOnChange> createState() => _PopOnChangeState();
}

class _PopOnChangeState extends State<PopOnChange>
    with SingleTickerProviderStateMixin {
  // Created in initState (not lazily): under reduced motion the controller is
  // never read while mounted, and a lazy field would first be created inside
  // dispose() — the same lifecycle bug fixed in PressableScale.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: Motion.emphasized);
  }

  @override
  void didUpdateWidget(covariant PopOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger) {
      _controller
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) return widget.child;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // A single hump: 0 → 1 → 0 scaled around the overshoot amount.
        final wave = _controller.value == 0
            ? 0.0
            : (1 - (2 * _controller.value - 1).abs());
        final eased = Curves.easeOut.transform(wave);
        final scale = 1 + (widget.maxScale - 1) * eased;
        return Transform.scale(scale: scale, child: child);
      },
      child: widget.child,
    );
  }
}

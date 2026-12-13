import 'package:flutter/material.dart';

import 'menu_bridge_style.dart';

// Keep the toolbar subtree mounted when a live preference interrupts its fade.
// A duration-only change does not finish an already running implicit animation.
class MenuHudPlacementToolbarOpacity extends ImplicitlyAnimatedWidget {
  const MenuHudPlacementToolbarOpacity({
    required this.opacity,
    required this.reduceMotion,
    required this.child,
    super.key,
  }) : super(
         duration: reduceMotion
             ? Duration.zero
             : const Duration(milliseconds: 150),
       );

  final double opacity;
  final bool reduceMotion;
  final Widget child;

  @override
  AnimatedWidgetBaseState<MenuHudPlacementToolbarOpacity> createState() =>
      _PlacementToolbarOpacityState();
}

class _PlacementToolbarOpacityState
    extends AnimatedWidgetBaseState<MenuHudPlacementToolbarOpacity> {
  Tween<double>? _opacity;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _opacity = visitor(
      _opacity,
      widget.opacity,
      (value) => Tween<double>(begin: value as double),
    ) as Tween<double>?;
  }

  @override
  void didUpdateWidget(MenuHudPlacementToolbarOpacity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion) controller.value = 1;
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _opacity!.animate(animation),
    child: widget.child,
  );
}

/// A full-surface paint layer that never takes the pointer.
class MenuHudPlacementPaintLayer extends StatelessWidget {
  const MenuHudPlacementPaintLayer(this.painter, {super.key});

  final CustomPainter painter;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(child: CustomPaint(painter: painter)),
  );
}

/// Where the placement toolbar sits: centred at [top] until dragged to
/// [offset], faded and click-through while a block is dragged.
class MenuHudPlacementToolbarDock extends StatelessWidget {
  const MenuHudPlacementToolbarDock({
    required this.offset,
    required this.top,
    required this.faded,
    required this.reduceMotion,
    required this.child,
    super.key,
  });

  final Offset? offset;
  final double top;
  final bool faded, reduceMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
    left: offset?.dx ?? 0,
    right: offset == null ? 0 : null,
    top: offset?.dy ?? top,
    child: IgnorePointer(
      ignoring: faded,
      child: MenuHudPlacementToolbarOpacity(
        opacity: faded ? .18 : 1,
        reduceMotion: reduceMotion,
        child: Align(
          alignment: Alignment.topCenter,
          widthFactor: offset == null ? null : 1,
          child: child,
        ),
      ),
    ),
  );
}

/// The placement layer's text style.
const menuHudPlacementTextStyle = TextStyle(
  fontFamily: 'Source Sans 3',
  fontFamilyFallback: ['Source Han Sans CN'],
  color: BridgeInk.text,
  fontSize: 14,
  height: 1.4,
);

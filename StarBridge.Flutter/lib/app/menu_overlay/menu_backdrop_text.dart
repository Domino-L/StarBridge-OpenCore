import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../design_system/styles/menu_bridge_theme.dart';

/// D1046 通透: menu windows let the game show through, so the menu's own
/// text behind a window would ghost through it. Text blocks of the menu
/// desktop report where they are; a window lays a soft, nearly opaque patch
/// under its content only where it lies over one of them.
class MenuBackdropTextRegistry extends ChangeNotifier {
  final Map<Object, Rect> _rects = {};
  Iterable<Rect> get rects => _rects.values;

  bool _disposed = false;

  /// Reports arrive after the frame, possibly once the menu has closed.
  void report(Object owner, Rect? rect) {
    if (_disposed) return;
    final changed = rect == null
        ? _rects.remove(owner) != null
        : _rects[owner] != rect;
    if (rect != null) _rects[owner] = rect;
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class MenuBackdropTextScope
    extends InheritedNotifier<MenuBackdropTextRegistry> {
  const MenuBackdropTextScope({
    super.key,
    required MenuBackdropTextRegistry registry,
    required super.child,
  }) : super(notifier: registry);

  static MenuBackdropTextRegistry? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MenuBackdropTextScope>()?.notifier;

  static MenuBackdropTextRegistry? watch(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MenuBackdropTextScope>()
      ?.notifier;
}

/// Marks a block of menu desktop text that a window may lie over.
class MenuBackdropText extends SingleChildRenderObjectWidget {
  const MenuBackdropText({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMenuBackdropText(MenuBackdropTextScope.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMenuBackdropText renderObject,
  ) => renderObject.registry = MenuBackdropTextScope.of(context);
}

class RenderMenuBackdropText extends RenderProxyBox {
  RenderMenuBackdropText(this.registry);
  MenuBackdropTextRegistry? registry;
  Rect? _reported;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final rect = localToGlobal(Offset.zero) & size;
    if (rect == _reported) return;
    _reported = rect;
    final target = registry;
    // Windows rebuild from the report, so it waits for the frame to end.
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => target?.report(this, attached ? _reported : null),
    );
  }

  @override
  void detach() {
    final target = registry;
    _reported = null;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => target?.report(this, null),
    );
    super.detach();
  }
}

/// Paints a window's backing patches under its content: over menu text
/// ([text], global) and over other open windows below it ([below], local).
class MenuBackdropGuard extends SingleChildRenderObjectWidget {
  const MenuBackdropGuard({
    super.key,
    required this.text,
    required this.below,
    required this.origin,
    super.child,
  });

  final List<Rect> text;
  final List<Rect> below;

  /// The window's place in the workspace; a move repaints the patches.
  final Offset origin;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMenuBackdropGuard(text, below, origin, MenuBridgeTheme.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMenuBackdropGuard renderObject,
  ) => renderObject.update(text, below, origin, MenuBridgeTheme.of(context));
}

class RenderMenuBackdropGuard extends RenderProxyBox {
  RenderMenuBackdropGuard(this._text, this._below, this._origin, this._theme);
  List<Rect> _text;
  List<Rect> _below;
  Offset _origin;
  MenuBridgeTheme _theme;

  void update(
    List<Rect> text,
    List<Rect> below,
    Offset origin,
    MenuBridgeTheme theme,
  ) {
    if (listEquals(text, _text) &&
        listEquals(below, _below) &&
        origin == _origin &&
        theme == _theme) {
      return;
    }
    _text = text;
    _below = below;
    _origin = origin;
    _theme = theme;
    markNeedsPaint();
  }

  /// The window fill plus this patch reaches the theme's backdropOpacity.
  static Color patchFor(MenuBridgeTheme theme) {
    final fill = theme.surface;
    final rest = 1 - fill.a;
    final gap = 1 - theme.backdropOpacity;
    final alpha = rest <= gap ? 0.0 : 1 - gap / rest;
    return fill.withValues(alpha: alpha);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final color = patchFor(_theme);
    if (color.a > 0 && (_text.isNotEmpty || _below.isNotEmpty)) {
      final bounds = offset & size;
      final global = localToGlobal(Offset.zero);
      final soft = Paint()
        ..color = color
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      final canvas = context.canvas;
      canvas.save();
      // Painted under the window's own fill, inside its round corners.
      canvas.clipRRect(
        RRect.fromRectAndRadius(bounds, Radius.circular(_theme.radiusWindow)),
      );
      for (final rect in _text) {
        final local = rect.shift(offset - global).inflate(10);
        if (local.overlaps(bounds)) canvas.drawRect(local, soft);
      }
      final solid = Paint()..color = color;
      for (final rect in _below) {
        canvas.drawRect(rect.shift(offset), solid);
      }
      canvas.restore();
    }
    super.paint(context, offset);
  }
}

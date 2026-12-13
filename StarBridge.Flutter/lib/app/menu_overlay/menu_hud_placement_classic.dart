import 'package:flutter/services.dart';

import '../../features/overlay_settings/overlay_workspace_layout_geometry.dart';
import '../../features/overlay_settings/overlay_workspace_models.dart';

/// The classic overlay's placement geometry for [MenuHudPlacementLayer]: where
/// each block sits and where a drag or a nudge takes it. The visor has its own
/// rules in `menu_hud_placement_visor.dart`.
abstract final class MenuHudClassicPlacement {
  /// The layout blocks that are placed from the workspace layout.
  static const layoutModules = ['Notice', 'Squads', 'Members', 'Chat'];

  /// The shown blocks' screen rectangles; [events] is asked only when shown.
  static Map<String, Rect> rects(
    List<OverlayWorkspaceLayoutItem> items,
    bool Function(String key) visible,
    Rect Function() events,
    Size surface,
  ) {
    final shown = [
      for (final item in items)
        if (layoutModules.contains(item.key) && visible(item.key)) item,
    ];
    final rects = OverlayWorkspaceLayoutGeometry.resolveItems(
      shown,
      surfaceSize: surface,
    );
    if (visible('Events')) rects['Events'] = events();
    if (visible('Crosshair')) {
      rects['Crosshair'] = Rect.fromCenter(
        center: surface.center(Offset.zero),
        width: 80,
        height: 80,
      );
    }
    return rects;
  }

  /// The events strip dragged by [dy] from [start]: the side under the pointer
  /// and its top as a share of the free height, snapped to the edges and the
  /// middle ([align]) and to a 16 px grid ([grid]).
  static ({String side, double y}) eventsDrag({
    required Rect start,
    required double dy,
    required Offset pointer,
    required Size surface,
    required bool align,
    required bool grid,
  }) {
    final available = (surface.height - start.height).clamp(
      1.0,
      double.infinity,
    );
    var top = (start.top + dy).clamp(0.0, available);
    if (align) {
      for (final target in [0.0, available / 2, available]) {
        if ((top - target).abs() <=
            OverlayWorkspaceLayoutGeometry.edgeSnapThreshold) {
          top = target;
        }
      }
    }
    if (grid && top != 0 && top != available) {
      top = (top / 16).round() * 16.0;
    }
    final side = pointer.dx < surface.width / 2 ? 'Left' : 'Right';
    return (side: side, y: top / available);
  }

  /// A layout block moved or resized by [delta] from [start].
  static OverlayWorkspaceLayoutItem itemDrag({
    required OverlayWorkspaceLayoutItem start,
    required List<OverlayWorkspaceLayoutItem> layout,
    required Offset delta,
    required bool resize,
    required bool grid,
    required bool align,
    required Size surface,
  }) => resize
      ? OverlayWorkspaceLayoutGeometry.resize(
          item: start,
          layout: layout,
          delta: delta,
          snapPixels: grid ? 16 : 0,
          smartSnap: align,
          surfaceSize: surface,
        )
      : OverlayWorkspaceLayoutGeometry.move(
          item: start,
          layout: layout,
          delta: delta,
          snapPixels: grid ? 16 : 0,
          smartSnap: align,
          surfaceSize: surface,
        );

  /// The events strip's top share after an arrow-key nudge of [dy].
  static double eventsNudge(Rect rect, double dy, Size surface) {
    final available = (surface.height - rect.height).clamp(
      1.0,
      double.infinity,
    );
    return ((rect.top + dy).clamp(0.0, available)) / available;
  }

  /// A layout block after an arrow-key nudge; the notice moves only across.
  static OverlayWorkspaceLayoutItem itemNudge(
    OverlayWorkspaceLayoutItem item,
    Offset delta,
    Size surface,
  ) {
    var next = item;
    if (delta.dx != 0) {
      next = OverlayWorkspaceLayoutGeometry.nudge(
        next,
        'x',
        delta.dx,
        surfaceSize: surface,
      );
    }
    if (delta.dy != 0 && item.key != 'Notice') {
      next = OverlayWorkspaceLayoutGeometry.nudge(
        next,
        'y',
        delta.dy,
        surfaceSize: surface,
      );
    }
    return next;
  }

  /// The nudge for an arrow key: 1 px, 10 px with Shift; null for other keys.
  static Offset? arrowStep(LogicalKeyboardKey key, {required bool shift}) {
    final step = shift ? 10.0 : 1.0;
    return switch (key) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
  }

  /// Where a selected block's tools sit. A top-docked notice keeps its tools
  /// beside it, clear of the main bar; others go above, or below near the top.
  static Offset toolsAt(String key, Rect rect, Size surface) {
    final beside = key == 'Notice' && rect.center.dy < surface.height / 2;
    final above = rect.top > 70;
    return Offset(
      beside
          ? (rect.right + 12).clamp(0, surface.width - 480).toDouble()
          : rect.left.clamp(8, surface.width - 480).toDouble(),
      beside
          ? 6
          : above
          ? rect.top - 62
          : rect.bottom + 34,
    );
  }
}

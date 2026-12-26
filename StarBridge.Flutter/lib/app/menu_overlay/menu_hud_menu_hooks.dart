import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../features/overlay_settings/overlay_workspace_layout_geometry.dart';
import 'menu_backdrop_text.dart';
import 'menu_bridge_preview.dart';
import 'menu_hud_placement.dart';
import 'menu_hud_quick_view.dart';

/// Small seams used by [MenuBridgePreview]; kept here so the preview stays a
/// thin composition of the information-overlay entry points.

/// Header button: switch the overlay directly (the dock opens the panel).
void menuHudToggle(MenuBridgePreview widget) {
  if (widget.settingsPreview || !widget.visible) return;
  if (widget.features['hud']?.busy ?? false) return;
  widget.onFeatureAction?.call('hud', 'toggle', '');
}

/// Arrange mode replaces the whole menu (no scrim, no chrome, no windows).
Widget? menuHudPlacementFor(MenuBridgePreview widget) {
  final quick = widget.features['hud']?.hudQuick;
  final act = widget.onFeatureAction;
  if (quick == null || !quick.placing || act == null) return null;
  return MenuHudPlacementLayer(
    view: quick,
    onAction: (key, value) => act('hud', key, value),
    onDismiss: widget.onDismiss,
  );
}

/// The menu scrim. While the quick panel is open it leaves the visible
/// overlay modules undimmed, so changes are judged at real brightness.
class MenuHudScrim extends StatelessWidget {
  const MenuHudScrim({
    super.key,
    required this.scrimKey,
    required this.color,
    this.quick,
  });
  final Key scrimKey;
  final Color color;
  final MenuHudQuickView? quick;
  @override
  Widget build(BuildContext context) {
    final quick = this.quick;
    if (quick == null || quick.layout.isEmpty) {
      return ColoredBox(key: scrimKey, color: color);
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final holes = _holes(quick, bounds.biggest);
        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              key: scrimKey,
              painter: _Scrim(color, holes),
              child: const SizedBox.expand(),
            ),
            // D1052: a see-through window over a lit module backs it like
            // menu text, so the module does not show through the window.
            for (final rect in holes)
              Positioned.fromRect(
                rect: rect,
                child: const MenuBackdropText(child: SizedBox.expand()),
              ),
          ],
        );
      },
    );
  }
}

List<Rect> _holes(MenuHudQuickView quick, Size size) => [
  ...OverlayWorkspaceLayoutGeometry.resolveItems([
    for (final item in quick.layout)
      if (quick.modules[item.key] ?? false) item,
  ], surfaceSize: size).values,
  if (quick.modules['Events'] ?? false)
    OverlayWorkspaceLayoutGeometry.resolveEventNotificationRect(
      surfaceWidth: size.width,
      surfaceHeight: size.height,
      side: quick.eventSide,
      normalizedY: quick.eventY,
      preferredHeight:
          OverlayWorkspaceLayoutGeometry
              .singleEventNotificationPlacementHeight *
          2,
    ),
];

class _Scrim extends CustomPainter {
  const _Scrim(this.color, this.holes);
  final Color color;
  final List<Rect> holes;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..fillType = PathFillType.evenOdd;
    path.addRect(Offset.zero & size);
    for (final rect in holes) {
      path.addRect(rect);
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Scrim old) =>
      old.color != color || !listEquals(old.holes, holes);
}

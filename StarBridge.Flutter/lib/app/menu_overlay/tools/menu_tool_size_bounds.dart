import 'dart:ui';

import '../menu_workspace_controller.dart';
import 'menu_relay_page_bounds.dart';

enum MenuToolSize { small, medium, large }

/// Bottom band kept clear by the small and medium tiers: the menu toolbar
/// sits there (about 575–672 on a 720 px desktop).
const menuToolDockReserve = 160.0;

Rect menuToolSizeBounds(MenuToolSize size, Size viewport) => switch (size) {
  MenuToolSize.small => Rect.fromLTWH(
    28,
    88,
    360,
    (viewport.height - 88 - menuToolDockReserve).clamp(240.0, double.infinity),
  ),
  MenuToolSize.medium => _mediumBounds(viewport),
  MenuToolSize.large => initialRelayPageBounds(viewport),
};

Rect _mediumBounds(Size viewport) {
  final width = viewport.width.clamp(320.0, 820.0);
  // Upper middle; the lower band stays free for the menu toolbar.
  const top = 64.0;
  final height = (viewport.height - top - menuToolDockReserve).clamp(
    240.0,
    600.0,
  );
  return Rect.fromLTWH((viewport.width - width) / 2, top, width, height);
}

MenuPanelSpec menuToolPanelSpec({
  required String id,
  required MenuToolSize size,
  required Size minimumSize,
  Rect Function(Size viewport)? boundsOverride,
}) {
  final bounds =
      boundsOverride ?? (viewport) => menuToolSizeBounds(size, viewport);
  return MenuPanelSpec(
    id: id,
    initialBounds: bounds(const Size(1280, 720)),
    viewportBounds: bounds,
    minimumSize: minimumSize,
  );
}

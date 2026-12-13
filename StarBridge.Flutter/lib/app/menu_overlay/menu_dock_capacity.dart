import 'package:flutter/widgets.dart';

import '../../platform/window/menu_toolbar_preferences.dart';
import 'tools/menu_tool_descriptor.dart';
import 'tools/menu_tools.dart';

/// Width of one toolbar cell for the chosen density (方案 5.1: 66 / 82 / 94).
double menuDockCellWidth(String density) => switch (density) {
  'compact' => 66,
  'comfortable' => 94,
  _ => 82,
};

/// Spare width kept twice in the capacity budget. The toolbar has no dividers
/// any more (12-06); the reserve stays so the same number of tools fit.
const menuDockDividerWidth = 24.0;

/// The pinned tools the toolbar shows, split by what fits on this screen.
/// The toolbar may use at most 80% of the screen width, minus the fixed
/// “全部工具” cell. Tools past the cap stay pinned — the saved order is never
/// changed — and are listed at the top of the all-tools panel instead.
final class MenuDockLayout {
  const MenuDockLayout(
    this.shown,
    this.overflow,
    this.capacity, {
    this.rowLimit,
  });
  final List<(String, MenuToolDescriptor, bool)> shown;
  final List<String> overflow;
  final int capacity;

  /// The toolbar row width this split was measured against.
  final double? rowLimit;

  bool get full => overflow.isNotEmpty || shown.length >= capacity;

  /// [rowLimit]: the width the toolbar row really has (chrome padding,
  /// interface scale), so cells never overflow even below the 80% rule.
  static MenuDockLayout of(
    MenuToolbarPreferences preferences,
    MenuToolCapabilities capabilities,
    double screenWidth, {
    double? rowLimit,
  }) {
    final cell = menuDockCellWidth(preferences.density);
    var width = screenWidth * .8;
    if (rowLimit != null && rowLimit.isFinite && rowLimit < width) {
      width = rowLimit;
    }
    final room = width - cell - menuDockDividerWidth * 2;
    final capacity = (room / cell).floor().clamp(1, 64);
    final pinned = <(String, MenuToolDescriptor, bool)>[
      for (final id in preferences.order)
        if (menuToolsById[id] case final tool?
            when !preferences.hidden.contains(id))
          if (!tool.hideWhenUnavailable || tool.canOpen(capabilities))
            (tool.id, tool, tool.canOpen(capabilities)),
    ];
    return MenuDockLayout(
      List.unmodifiable(pinned.take(capacity)),
      List.unmodifiable([for (final row in pinned.skip(capacity)) row.$1]),
      capacity,
      rowLimit: rowLimit,
    );
  }
}

/// The screen width for the 80% rule. A test or host may replace the whole
/// MediaQuery (for a text scale) and leave its size empty; the view still
/// knows the real size then.
double menuScreenWidth(BuildContext context) {
  final width = MediaQuery.maybeSizeOf(context)?.width ?? 0;
  if (width > 0) return width;
  final view = View.maybeOf(context);
  return view == null ? 0 : view.physicalSize.width / view.devicePixelRatio;
}

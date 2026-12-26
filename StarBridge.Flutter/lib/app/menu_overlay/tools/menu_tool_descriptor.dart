import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/menu_bridge_glyph.dart';
import '../menu_bridge_workspace.dart';
import '../menu_workspace_controller.dart';
import 'menu_tool_size_bounds.dart';

export 'menu_tool_size_bounds.dart' show MenuToolSize;

enum MenuToolGroup { social, fleetTrade, gameTools, desktopTools }

final class MenuToolCapabilities {
  const MenuToolCapabilities({
    this.features = false,
    this.localTools = false,
    this.hangar = false,
    this.comms = false,
    this.relayPages = const {},
  });

  /// [comms]: live communications data exists; without it the window shows
  /// the static preview at its fixed 0.7.3 size.
  final bool features, localTools, hangar, comms;
  final Set<String> relayPages;
}

final class MenuToolDescriptor {
  const MenuToolDescriptor({
    required this.id,
    required this.icon,
    required this.group,
    required this.keywords,
    required this.size,
    required this.canOpen,
    required this.minimumSize,
    this.boundsOverride,
    required this.build,
    required this.addedIn,
    required this.defaultPinned,
    this.windowIcon = StarBridgeIconSemantic.friends,
    this.windowTitleKey,
    this.hideWhenUnavailable = false,
    this.chromeHidden,
    this.inLegacyPreferences = false,
  });

  final String id;
  String get titleKey => 'menu.tools.$id';
  String get shortTitleKey => '$titleKey.short';
  final MenuGlyph icon;
  final MenuToolGroup group;
  final List<String> keywords;
  final MenuToolSize size;
  final bool Function(MenuToolCapabilities) canOpen;
  final Size minimumSize;

  /// Capability-dependent geometry for tools whose content needs an exception.
  final MenuPanelSpec Function(MenuToolCapabilities)? boundsOverride;

  MenuPanelSpec initialBounds(MenuToolCapabilities capabilities) =>
      boundsOverride?.call(capabilities) ??
      menuToolPanelSpec(id: id, size: size, minimumSize: minimumSize);
  final Widget Function(BuildContext, MenuBridgeWorkspace) build;
  final String addedIn;
  final bool defaultPinned;
  final StarBridgeIconSemantic windowIcon;
  final String? windowTitleKey;
  final bool hideWhenUnavailable;
  final ValueListenable<bool> Function(MenuBridgeWorkspace)? chromeHidden;

  /// Frozen membership of the 0.7.3 wire projection.
  final bool inLegacyPreferences;
}

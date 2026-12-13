import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import 'community_ships_copy.dart';
import 'community_ships_port.dart';

/// Right-click menu of a shared ship card, row or owner-group tile (context
/// menu step 5): 查看档案 / 复制船名. 举报舰船图片 stays in the detail pane: it
/// needs the image version and report permission only the pane has read.
List<StarBridgeMenuEntry> communityShipMenu(
  BuildContext context,
  CommunitySharedShip ship, {
  VoidCallback? details,
}) {
  final name = (ship.displayName.isEmpty ? ship.code : ship.displayName).trim();
  return [
    if (details != null)
      _entry('details', communityShipsText(context, 'details'), details),
    if (name.isNotEmpty)
      _entry(
        'copy-name',
        _pick(context, '复制船名', '複製船名', 'Copy ship name'),
        () => unawaited(Clipboard.setData(ClipboardData(text: name))),
        group: 'copy',
      ),
  ];
}

/// The reader's name for the menu ("舰船操作").
String communityShipMenuLabel(BuildContext context) =>
    _pick(context, '舰船操作', '艦船操作', 'Ship actions');

String _pick(BuildContext context, String cn, String tw, String en) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode != 'zh') return en;
  return locale.scriptCode == 'Hant' ||
          const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
      ? tw
      : cn;
}

StarBridgeMenuEntry _entry(
  String id,
  String label,
  VoidCallback run, {
  Object? group,
}) => StarBridgeMenuEntry(
  id: id,
  label: label,
  controlKey: ValueKey('community-ship-menu-$id'),
  group: group,
  child: Text(label),
  onActivate: (source) =>
      unawaited(runStarBridgeActivation<void>(source, () async => run())),
);

/// A shared ship card, row or owner tile with its right-click menu.
/// [rowButtons]: the tile holds its own buttons (owner chip, details), which
/// stay separate reader nodes; a plain tile reads as one node with the action.
class CommunityShipMenuRegion extends StatelessWidget {
  const CommunityShipMenuRegion({
    required this.ship,
    required this.details,
    required this.child,
    this.rowButtons = true,
    super.key,
  });

  final CommunitySharedShip ship;
  final VoidCallback? details;
  final Widget child;
  final bool rowButtons;

  @override
  Widget build(BuildContext context) => StarBridgeContextMenu(
    mergeSemantics: !rowButtons,
    semanticLabel: communityShipMenuLabel(context),
    entries: communityShipMenu(context, ship, details: details),
    child: child,
  );
}

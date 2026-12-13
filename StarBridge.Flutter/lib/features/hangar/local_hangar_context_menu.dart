import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import 'local_hangar_copy.dart';
import 'local_hangar_names.dart';
import 'local_hangar_port.dart';

/// Right-click menu of a local hangar card or list row (context menu step 5):
/// 查看详情 / 收藏或取消收藏 / 编辑昵称与备注… / 复制船名. Each action is the
/// page's own; an action the page cannot offer now (a ship from the log, the
/// legacy profile, a save in progress) is left out. No ship-level action is
/// destructive, so nothing is red or confirmed.
List<StarBridgeMenuEntry> localHangarShipMenu(
  BuildContext context,
  LocalHangarShip ship, {
  VoidCallback? details,
  VoidCallback? favorite,
  VoidCallback? edit,
}) {
  final c = LocalHangarCopy(context);
  final name = LocalHangarNames.primary(Localizations.localeOf(context), ship);
  return [
    if (details != null) _entry('details', c.viewDetails, details),
    if (favorite != null)
      _entry('favorite', ship.isFavorite ? c.unfavorite : c.favorite, favorite),
    if (edit != null)
      _entry(
        'edit',
        c.pick('编辑昵称与备注…', '編輯暱稱與備註…', 'Edit nickname and notes…'),
        edit,
      ),
    if (name.trim().isNotEmpty)
      _entry(
        'copy-name',
        c.pick('复制船名', '複製船名', 'Copy ship name'),
        () => unawaited(Clipboard.setData(ClipboardData(text: name.trim()))),
        group: 'copy',
      ),
  ];
}

/// The reader's name for the menu ("舰船操作").
String localHangarShipMenuLabel(BuildContext context) =>
    LocalHangarCopy(context).pick('舰船操作', '艦船操作', 'Ship actions');

StarBridgeMenuEntry _entry(
  String id,
  String label,
  VoidCallback run, {
  Object? group,
}) => StarBridgeMenuEntry(
  id: id,
  label: label,
  controlKey: ValueKey('hangar-menu-$id'),
  group: group,
  child: Text(label),
  onActivate: (source) =>
      unawaited(runStarBridgeActivation<void>(source, () async => run())),
);

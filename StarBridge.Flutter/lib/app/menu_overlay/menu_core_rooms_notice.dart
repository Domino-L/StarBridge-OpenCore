import 'package:flutter/material.dart';

import 'menu_feature_session.dart';
import 'menu_feature_view.dart';
import 'menu_overlay_text.dart';

/// Marks the rooms view published while SCM Core owns groups and rooms.
const menuCoreRoomsMarker = 'coreSpaces';

/// C6: with the page relay the rooms tool shows the client's own Core page;
/// without it, instead of an empty tool that waits forever, it says where
/// rooms went.
final class MenuCoreRoomsNotice extends MenuFeatureSession {
  MenuCoreRoomsNotice(
    void Function(Map<String, Object?>) publish, {
    super.locale,
  }) : super(publish, const Stream.empty());

  @override
  void reset() {}

  @override
  Future<Map<String, Object?>> read() async => const {
    'state': 'unavailable',
    'title': menuCoreRoomsMarker,
    'notice': MenuOverlayText('menu.overlay.rooms.movedToMain'),
  };

  @override
  Future<void> closePort() async {}
}

bool isMenuCoreRoomsNotice(MenuFeatureView view) =>
    view.state == 'unavailable' && view.title == menuCoreRoomsMarker;

class MenuCoreRoomsNoticePanel extends StatelessWidget {
  const MenuCoreRoomsNoticePanel({required this.view, super.key});
  final MenuFeatureView view;

  @override
  Widget build(BuildContext context) => Center(
    key: const ValueKey('menu-core-rooms-notice'),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(view.notice, textAlign: TextAlign.center),
    ),
  );
}

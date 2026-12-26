import 'package:flutter/widgets.dart';

import '../../design_system/icons/icon_semantic.dart';
import 'menu_overlay_locale.dart';

/// Index only labels, never editor values (paths, favourites or drafts).
enum MenuSettingsGroup {
  shortcuts('workspace.shortcuts', StarBridgeIconSemantic.settings, [
    'shortcut.title',
    'shortcut.enabled',
    'shortcut.close',
  ]),
  window('overlay.settings.window', StarBridgeIconSemantic.windowRestore, [
    'restore.title',
    'restore.safeNext',
    'restore.session',
    'restore.restart',
    'restore.focus',
    'restore.crash',
    'overlay.window.snap',
    'overlay.window.resetLayout',
  ]),
  display('overlay.settings.display', StarBridgeIconSemantic.overlay, [
    'display.title',
    'display.appearance',
    'display.interfaceScale',
    'display.textScale',
    'display.reduceMotion',
    'display.highContrast',
    'display.tooltipDelay',
    'display.time',
    'display.showClock',
    'display.showDate',
    'display.clockFormat',
    'display.showPresence',
    'display.showContext',
    'display.showScene',
    'display.showMembers',
    'display.showShip',
    'display.showLocation',
    'display.showServer',
    'display.privacy',
    'display.streamerPrivacy',
    'display.showRoomCode',
  ]),
  social('social.title', StarBridgeIconSemantic.friends, [
    'social.notifications',
    'social.sound',
    'social.showAvatars',
    'social.preview',
    'social.friendSort',
  ]),
  dim('overlay.window.dimming', StarBridgeIconSemantic.scene, [
    'overlay.window.dimming',
  ]),
  toolbar('toolbar.title', StarBridgeIconSemantic.tools, [
    'toolbar.position',
    'toolbar.density',
    'toolbar.iconsOnly',
    'toolbar.showUnreadBadges',
    'toolbar.widgets',
    'toolbar.reset',
    'allTools.title',
  ]),
  browser('browser.title', StarBridgeIconSemantic.statusNetwork, [
    'browser.provider',
    'browser.tabLimit',
    'browser.links',
    'browser.pause',
    'browserFav.title',
    'browserFav.rename',
    'browserData.title',
    'browserData.clear',
  ]),
  image('workspace.image', StarBridgeIconSemantic.scene, [
    'image.title',
    'image.remember',
    'image.pinned',
    'image.openMode',
    'image.scaleMode',
    'image.opacity',
  ]),
  screenshot('workspace.screenshot', StarBridgeIconSemantic.generalData, [
    'screenshot.title',
    'screenshot.hideMenu',
    'screenshot.format',
    'screenshot.quality',
    'screenshot.copy',
    'screenshot.confirmation',
  ]),
  resume('overlay.settings.resume', StarBridgeIconSemantic.windowRestore, [
    'browser.resume.title',
    'browser.resume.enabled',
  ]),
  directory('screenshot.directory.title', StarBridgeIconSemantic.cache, [
    'screenshot.directory.choose',
    'screenshot.directory.open',
    'screenshot.directory.reset',
  ]);

  const MenuSettingsGroup(this.title, this.icon, this.rows);
  final String title;
  final StarBridgeIconSemantic icon;
  final List<String> rows;

  String label(BuildContext context) => menuText(context, 'menu.$title');

  bool matches(
    BuildContext context,
    String query, {
    required bool externalBrowser,
  }) {
    if (query.isEmpty || label(context).toLowerCase().contains(query)) {
      return true;
    }
    return [
      ...rows,
      if (this == browser && externalBrowser)
        'overlay.externalBrowser.settingLabel',
    ].any(
      (row) => menuText(context, 'menu.$row').toLowerCase().contains(query),
    );
  }
}

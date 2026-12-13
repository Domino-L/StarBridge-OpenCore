import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_browser_favorites_bar.dart';
import '../../menu_local_tools.dart';
import '../menu_tool_descriptor.dart';
import 'menu_browser_mode_gate.dart';

const _id = 'browser';
const browserTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.browser,
  group: MenuToolGroup.desktopTools,
  keywords: ['llq', 'browser'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 200),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.localTools;
// D346 A: built-in browser or the default browser's small window.
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    MenuBrowserModeGate(
      call: window.localTools!.call,
      preferences: window.externalBrowser,
      provider: window.localTools!.browser.provider,
      builtin: (context) => _builtin(window),
    );

Widget _builtin(MenuBridgeWorkspace window) => MenuBrowserTool(
      safeMode: window.safeMode,
      call: window.localTools!.call,
      workspace: window.controller,
      preferences: window.localTools!.browser,
      resume: window.browserResume,
      citizenPages: window.localTools!.citizenPages,
      favorites: MenuBrowserFavoritesSource(
        source: window.localTools!,
        read: () => window.localTools!.browserFavorites,
        write: (value) => window.localTools!.settings(favorites: value),
        websiteRoot: () => window.localTools!.scmWebsiteRoot,
      ),
    );

import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/overlay_settings/menu_browser_editor.dart';
import '../../features/overlay_settings/menu_external_browser_mode_field.dart';
import '../../platform/window/menu_external_browser_preferences.dart';
import 'menu_bridge_style.dart';
import 'menu_browser_data_card.dart';
import 'menu_compact_controls.dart';
import 'menu_local_tools.dart';
import 'menu_overlay_locale.dart';

/// The browser part of the in-game menu settings: the browser editor, where
/// web pages open (D346 A) and the favourites/sign-in card (D344).
class MenuBrowserSettingsSection extends StatelessWidget {
  const MenuBrowserSettingsSection({
    required this.tools,
    this.externalBrowser,
    super.key,
  });

  final MenuLocalToolsController tools;
  final MenuExternalBrowserPreferencesPort? externalBrowser;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      MenuBrowserEditor(
        showTitle: false,
        rowDivider: Divider(height: 1, color: Theme.of(context).dividerColor),
        value: tools.browser,
        onChanged: (value) => tools.settings(browser: value),
      ),
      if (externalBrowser case final port?) ...[
        const Divider(height: 24),
        _OpenModeRow(port: port, call: tools.call),
      ],
      const Divider(height: 24),
      MenuBrowserDataCard(
        favorites: tools.browserFavorites,
        onFavorites: (value) => tools.settings(favorites: value),
        call: tools.call,
      ),
    ],
  );
}

/// "Open web pages in" with the menu's light controls (D387). The small
/// window option is greyed with the reason when the default browser has none.
class _OpenModeRow extends StatefulWidget {
  const _OpenModeRow({required this.port, required this.call});
  final MenuExternalBrowserPreferencesPort port;
  final Future<Object?> Function(String, Map<String, Object?>) call;

  @override
  State<_OpenModeRow> createState() => _OpenModeRowState();
}

class _OpenModeRowState extends State<_OpenModeRow> {
  /// Null until known; an unknown answer greys nothing.
  bool? _supported;

  @override
  void initState() {
    super.initState();
    unawaited(_detect());
  }

  Future<void> _detect() async {
    Object? reply;
    try {
      reply = await widget.call('externalBrowserDetect', const {});
    } on Object {
      return;
    }
    if (mounted && reply is Map) {
      setState(() => _supported = reply is Map && reply['supported'] == true);
    }
  }

  @override
  Widget build(BuildContext context) => MenuExternalBrowserModeField(
    port: widget.port,
    builder: (context, value, onChanged, reason, retry) {
      String text(String key) =>
          menuText(context, 'menu.overlay.externalBrowser.$key');
      final unsupported = _supported == false;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          BridgeCaption(text('settingLabel')),
          const SizedBox(height: 4),
          // Narrow windows and large text scroll the segments sideways
          // instead of overflowing.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: MenuCompactSegments<MenuExternalBrowserMode>(
              key: const ValueKey('menu-browser-open-mode'),
              label: text('settingLabel'),
              value: value,
              options: [
                (MenuExternalBrowserMode.unset, text('settingAsk')),
                (MenuExternalBrowserMode.builtin, text('choiceBuiltin')),
                (MenuExternalBrowserMode.external, text('choiceExternal')),
              ],
              disabled: {
                if (unsupported && value != MenuExternalBrowserMode.external)
                  MenuExternalBrowserMode.external,
              },
              onChanged: onChanged,
            ),
          ),
          if (reason != null)
            BridgeCaption(
              reason,
              key: const ValueKey('menu-browser-open-mode-reason'),
            ),
          if (retry != null)
            BridgeMenuAction(
              key: const ValueKey('menu-browser-open-mode-retry'),
              label: menuText(context, 'menu.overlay.relay.retry'),
              onPressed: retry,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                menuText(context, 'menu.overlay.relay.retry'),
                style: TextStyle(
                  fontSize: 13,
                  color: MenuBridgeColors.of(context).blue,
                ),
              ),
            ),
          if (unsupported)
            BridgeCaption(
              text('settingUnsupported'),
              key: const ValueKey('menu-browser-open-mode-unsupported'),
            ),
        ],
      );
    },
  );
}

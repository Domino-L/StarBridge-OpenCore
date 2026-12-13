import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import 'menu_bridge_style.dart';
import 'menu_browser_state.dart';
import 'menu_overlay_locale.dart';

Widget buildMenuBrowserActions(
  BuildContext context, {
  required MenuBrowserTab? tab,
  required bool ready,
  required bool busy,
  required bool opening,
  required String? error,
  required Future<void> Function(String, {String? tabId}) action,
  required Future<void> Function() refreshConfiguration,
  required Future<void> Function() open,
}) => Wrap(
  spacing: 4,
  children: [
    for (final item in {
      'browserBack': menuText(context, 'menu.overlay.browser.back'),
      'browserForward': menuText(context, 'menu.overlay.browser.forward'),
      'browserReload': menuText(context, 'friends.refresh'),
    }.entries)
      BridgeMenuAction(
        label: item.value,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        onPressed:
            ready &&
                !busy &&
                tab != null &&
                (item.key != 'browserBack' || tab.back) &&
                (item.key != 'browserForward' || tab.forward)
            ? () => action(item.key, tabId: tab.id)
            : null,
        child: Text(item.value),
      ),
    if (tab?.loading == true)
      BridgeMenuAction(
        label: menuText(context, 'menu.overlay.browser.stop'),
        onPressed: busy ? null : () => action('browserStop', tabId: tab!.id),
        child: Text(menuText(context, 'menu.overlay.browser.stop')),
      ),
    if (error != null)
      BridgeMenuAction(
        label: menuText(context, 'friends.retry'),
        onPressed: opening || busy
            ? null
            : ready
            ? refreshConfiguration
            : open,
        child: Text(menuText(context, 'friends.retry')),
      ),
  ],
);

Widget buildMenuBrowserAddress(
  BuildContext context, {
  required TextEditingController address,
  required FocusNode addressFocus,
  required ValueChanged<String> onChanged,
  required VoidCallback navigate,
  required MenuBrowserTab? tab,
  required bool ready,
  required bool busy,
}) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 8),
  child: Row(
    children: [
      Expanded(
        child: StarBridgeFieldFrame(
          focusNode: addressFocus,
          builder: (context, focus) => TextField(
            key: const ValueKey('browser-address'),
            controller: address,
            focusNode: focus,
            maxLength: 2048,
            onChanged: onChanged,
            onSubmitted: (_) => runStarBridgeSynchronousActivation(
              InteractionSource.keyboard,
              navigate,
            ),
            decoration: InputDecoration(
              hintText: menuText(context, 'menu.overlay.browser.address'),
              counterText: '',
            ),
          ),
        ),
      ),
      BridgeMenuAction(
        label: menuText(context, 'menu.overlay.browser.go'),
        onPressed: ready && !busy && tab != null ? navigate : null,
        child: Text(menuText(context, 'menu.overlay.browser.go')),
      ),
    ],
  ),
);

Widget buildMenuBrowserBlankPage(
  BuildContext context,
  FocusNode addressFocus,
) => Center(
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(menuText(context, 'menu.overlay.browser.empty')),
        const SizedBox(height: 12),
        BridgeMenuAction(
          label: menuText(context, 'menu.overlay.browser.address'),
          onPressed: () {
            addressFocus.requestFocus();
            final inputContext = addressFocus.context;
            if (inputContext != null) {
              unawaited(Scrollable.ensureVisible(inputContext));
            }
          },
          child: Text(menuText(context, 'menu.overlay.browser.address')),
        ),
      ],
    ),
  ),
);

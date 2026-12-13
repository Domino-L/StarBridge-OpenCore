import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../../../design_system/interaction/starbridge_activation_origin.dart';
import '../../../../design_system/interaction/starbridge_field_frame.dart';
import '../../menu_bridge_style.dart';
import '../../menu_browser_address.dart';
import '../../menu_overlay_locale.dart';

/// What the default-browser window is doing, as reported by the runner.
enum MenuExternalBrowserStatus {
  idle,
  opening,
  open,
  closed,
  notFound,
  unsupported,
}

/// The slim bar the menu keeps in default-browser window mode: an address
/// field, "Open", "Use built-in" and one status line. The page itself shows
/// in the browser's `--app` window, which has no address bar of its own.
/// Talks to the outside only through callbacks; never calls native code.
class MenuExternalBrowserBar extends StatefulWidget {
  const MenuExternalBrowserBar({
    required this.status,
    required this.onOpen,
    required this.onUseBuiltin,
    this.browser,
    this.provider = 'bing-global',
    this.enabled = true,
    super.key,
  });

  final MenuExternalBrowserStatus status;

  /// `edge` or `chrome`; only used in the status line.
  final String? browser;

  /// Search provider for input that is not an address (same rule as the
  /// built-in browser: only http/https, anything else is a search).
  final String provider;
  final bool enabled;
  final ValueChanged<Uri> onOpen;
  final VoidCallback onUseBuiltin;

  @override
  State<MenuExternalBrowserBar> createState() => _MenuExternalBrowserBarState();
}

class _MenuExternalBrowserBarState extends State<MenuExternalBrowserBar> {
  final _address = TextEditingController();
  final _focus = FocusNode();
  bool _invalid = false;

  @override
  void dispose() {
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _open() {
    if (!widget.enabled) return;
    final input = _address.text.trim();
    if (input.isEmpty) return;
    final uri = menuBrowserAddress(input, provider: widget.provider);
    setState(() => _invalid = uri == null);
    if (uri != null) widget.onOpen(uri);
  }

  String _status(BuildContext context) {
    String text(String key, [Map<String, Object?> arguments = const {}]) =>
        menuText(context, 'menu.overlay.externalBrowser.$key', arguments);
    if (_invalid) {
      return menuText(context, 'menu.overlay.browser.invalidAddress');
    }
    return switch (widget.status) {
      MenuExternalBrowserStatus.idle => text('idle'),
      MenuExternalBrowserStatus.opening => text('opening'),
      MenuExternalBrowserStatus.open => switch (widget.browser) {
        'edge' => text('openedIn', {'browser': text('edge')}),
        'chrome' => text('openedIn', {'browser': text('chrome')}),
        _ => text('openedGeneric'),
      },
      MenuExternalBrowserStatus.closed => text('closed'),
      MenuExternalBrowserStatus.notFound => text('notFound'),
      MenuExternalBrowserStatus.unsupported => text('unsupported'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = MenuBridgeColors.of(context);
    final warn =
        _invalid ||
        widget.status == MenuExternalBrowserStatus.notFound ||
        widget.status == MenuExternalBrowserStatus.unsupported;
    final open = menuText(context, 'menu.overlay.externalBrowser.open');
    final builtin = menuText(
      context,
      'menu.overlay.externalBrowser.useBuiltin',
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: StarBridgeFieldFrame(
                  focusNode: _focus,
                  builder: (context, focus) => TextField(
                    key: const ValueKey('external-browser-address'),
                    controller: _address,
                    focusNode: focus,
                    enabled: widget.enabled,
                    maxLength: 2048,
                    onChanged: (_) {
                      if (_invalid) setState(() => _invalid = false);
                    },
                    onSubmitted: (_) => runStarBridgeSynchronousActivation(
                      InteractionSource.keyboard,
                      _open,
                    ),
                    decoration: InputDecoration(
                      hintText: menuText(
                        context,
                        'menu.overlay.externalBrowser.addressHint',
                      ),
                      counterText: '',
                    ),
                  ),
                ),
              ),
              BridgeMenuAction(
                key: const ValueKey('external-browser-open'),
                label: open,
                onPressed: widget.enabled ? _open : null,
                child: Text(open),
              ),
              BridgeMenuAction(
                key: const ValueKey('external-browser-use-builtin'),
                label: builtin,
                onPressed: widget.enabled ? widget.onUseBuiltin : null,
                child: Text(builtin),
              ),
            ],
          ),
          Semantics(
            liveRegion: true,
            child: BridgeCaption(
              _status(context),
              key: const ValueKey('external-browser-status'),
              color: warn ? colors.amber : null,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../localization/app_strings.dart';

import '../../design_system/icons/window_control_icon.dart';
import '../../design_system/styles/window_caption_palette.dart';
import '../../design_system/interaction/starbridge_caption_action.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// Caption controls are 44 x 34. Notifications have minimize and close;
/// messages also have maximize. Native caption geometry is owned by the host.
class SocialWindowFrame extends StatelessWidget {
  const SocialWindowFrame({
    required this.title,
    required this.child,
    required this.control,
    this.maximized = false,
    this.popup = false,
    super.key,
  });
  final String title;
  final Widget child;
  final bool maximized;
  final void Function(String) control;
  final bool popup;
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    Widget button(String label, WindowGlyph icon, String command) => SizedBox(
      width: 44,
      height: 34,
      child: StarBridgeCaptionAction(
        label: label,
        padding: EdgeInsets.zero,
        iconSize: 15,
        style: IconButton.styleFrom(
          shape: const RoundedRectangleBorder(),
          foregroundColor: tokens.colors.textSecondary,
          hoverColor: command == 'close'
              ? WindowCaptionPalette.closeHover
              : WindowCaptionPalette.hover,
        ).copyWith(side: const WidgetStatePropertyAll(BorderSide.none)),
        onActivate: (_) => control(command),
        icon: WindowControlIcon(icon),
      ),
    );
    return Scaffold(
      backgroundColor: tokens.surfaces.raised.fill,
      body: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: tokens.surfaces.windowFrame,
            width: tokens.stroke.hairline,
          ),
        ),
        child: Column(
          children: [
            // Feedback 14 (12-03): the native drag strip is its own band in
            // the main window's title colour, holding the window buttons.
            Container(
              key: const ValueKey('social-window-caption'),
              height: 34,
              // The line is painted over the band so the 34 px geometry paired
              // with native hit-testing is unchanged.
              color: tokens.surfaces.chrome.fill,
              foregroundDecoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: tokens.surfaces.chrome.border),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 14),
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  button(
                    strings.text('window.minimize'),
                    WindowGlyph.minimize,
                    'minimize',
                  ),
                  if (!popup)
                    button(
                      strings.text(
                        maximized ? 'window.restore' : 'window.maximize',
                      ),
                      maximized ? WindowGlyph.restore : WindowGlyph.maximize,
                      'toggleMaximize',
                    ),
                  button(
                    strings
                        .text('window.closeNamed')
                        .replaceAll('{title}', title),
                    WindowGlyph.close,
                    'close',
                  ),
                ],
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../platform/window/window_chrome_port.dart';
import '../../localization/app_strings.dart';
import 'top_bar_window_drag.dart';
import 'window_controls.dart';

/// Caption for full-window pages that cover the shell (first-use setup): the
/// page header becomes the title bar. Its empty parts drag the window,
/// double-click maximises, and the standard minimise / maximise / close sit at
/// the top right, as on the shell's top bar (WG1-7: "为什么不能最大最小化").
class FirstUseWindowBar extends StatelessWidget {
  const FirstUseWindowBar({
    required this.windowChrome,
    required this.child,
    super.key,
  });

  final WindowChromePort windowChrome;

  /// The page's own header row.
  final Widget child;

  @override
  Widget build(BuildContext context) => TopBarWindowDrag(
    windowChrome: windowChrome,
    child: Row(
      key: const Key('first-use-window-bar'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: child),
        // During setup the window's close saves progress first, like the
        // page's own button (WG1-7 v3, user: "让关闭直接承担吗").
        WindowControls(
          windowChrome: windowChrome,
          closeTooltip: AppStrings.of(context).text('window.closeFirstUse'),
        ),
      ],
    ),
  );
}

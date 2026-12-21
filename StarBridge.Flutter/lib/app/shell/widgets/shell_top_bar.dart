import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../../design_system/appearance/appearance_scope.dart';
import '../../../design_system/appearance/frame_backing.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../../design_system/interaction/starbridge_page_motion.dart';
import '../../../platform/window/window_chrome_port.dart';
import '../../feature_registry.dart';
import '../../localization/app_strings.dart';
import '../chrome/shell_chrome_port.dart';
import '../chrome/shell_chrome_projection.dart';
import '../shell_layout_mode.dart';
import '../shell_navigation_controller.dart';
import 'overlay_scene_selector.dart';
import 'top_bar_actions.dart';
import 'top_bar_window_drag.dart';
import 'window_controls.dart';

class ShellTopBar extends StatelessWidget {
  const ShellTopBar({
    required this.selected,
    this.titleKey,
    required this.topBarDestinations,
    required this.accountMenuDestinations,
    required this.projection,
    required this.shellChrome,
    required this.mode,
    required this.onSelect,
    this.onPrepareWindow,
    required this.onAccountLogin,
    required this.onAccountLogout,
    required this.onAccountIssueAction,
    this.onAuthorizationUpgrade,
    required this.windowChrome,
    this.interaction = NavigationInteraction.keyboard,
    this.sharingIndicator,
    this.pointsIndicator,
    this.quietIndicator,
    this.accountWallpaperId,
    this.accountWallpaperBuilder,
    this.brand,
    super.key,
  });

  final FeatureDescriptor selected;
  final String? titleKey;
  final List<FeatureDescriptor> topBarDestinations;
  final List<FeatureDescriptor> accountMenuDestinations;
  final ShellChromeProjection projection;
  final ShellChromePort shellChrome;
  final ShellLayoutMode mode;
  final ValueChanged<FeatureDescriptor> onSelect;
  final Future<void> Function(FeatureDescriptor)? onPrepareWindow;
  final VoidCallback onAccountLogin;
  final VoidCallback onAccountLogout;
  final VoidCallback onAccountIssueAction;
  final VoidCallback? onAuthorizationUpgrade;
  final WindowChromePort windowChrome;
  final Widget? sharingIndicator;
  final Widget? pointsIndicator, quietIndicator;
  final ValueListenable<String>? accountWallpaperId;
  final Widget Function(String? id)? accountWallpaperBuilder;
  final NavigationInteraction interaction;

  /// Every settings entry (account, privacy, ...) opens the same settings page
  /// with its own section rail, and the rail can move to another section
  /// without changing the route, so the bar names the page, not the entry.
  String get _title =>
      titleKey ??
      (selected.navigationParentId == 'settings'
          ? 'navigation.settings'
          : selected.labelKey);

  /// The brand at the far left. It keeps one width for the window width, so
  /// docking or collapsing the sidebar below never moves the bar.
  final Widget? brand;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    return Container(
      height: tokens.density.topBarHeight,
      decoration: BoxDecoration(
        color: context.frameSurfaceFill(SurfaceRole.chrome),
        border: Border(
          bottom: BorderSide(
            color: tokens.surfaces.chrome.border,
            width: tokens.stroke.hairline,
          ),
        ),
      ),
      // Everything on the bar except its controls drags the window.
      child: TopBarWindowDrag(
        windowChrome: windowChrome,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const AppearanceSurfaceBackdrop(role: SurfaceRole.chrome),
            Row(
              textDirection: TextDirection.ltr,
              children: [
                if (brand != null) FrameBacking(child: brand!),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        Expanded(
                          // The title is not a control: it lets the press
                          // through to the drag layer.
                          child: IgnorePointer(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: tokens.space.lg,
                              ),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: FrameBacking(
                                  child: StarBridgeInteractionRegion(
                                    child: StarBridgePageSwitcher(
                                      key: const ValueKey(
                                        'shell-title-switcher',
                                      ),
                                      instant:
                                          interaction ==
                                          NavigationInteraction.keyboard,
                                      // 只显示页面名；说明小字按用户要求去掉（"去掉小字"）。
                                      child: Text(
                                        strings.text(_title),
                                        key: ValueKey(_title),
                                        maxLines: 1,
                                        overflow: TextOverflow.fade,
                                        softWrap: false,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: (constraints.maxWidth - 160).clamp(
                              tokens.density.controlHeight,
                              double.infinity,
                            ),
                          ),
                          child: FrameBacking(
                            child: OverlaySceneSelector(
                              projection: projection.overlay,
                              port: shellChrome,
                              mode: mode,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const TopBarDivider(),
                FrameBacking(
                  child: TopBarActions(
                    accountWallpaperId: accountWallpaperId,
                    accountWallpaperBuilder: accountWallpaperBuilder,
                    descriptors: topBarDestinations,
                    accountMenuDestinations: accountMenuDestinations,
                    projection: projection,
                    mode: mode,
                    onSelect: onSelect,
                    onPrepareWindow: onPrepareWindow,
                    onAccountLogin: onAccountLogin,
                    onAccountLogout: onAccountLogout,
                    onAccountIssueAction: onAccountIssueAction,
                    onAuthorizationUpgrade: onAuthorizationUpgrade,
                    sharingIndicator: sharingIndicator,
                    pointsIndicator: pointsIndicator,
                    quietIndicator: quietIndicator,
                  ),
                ),
                SizedBox(width: tokens.space.xs),
                FrameBacking(child: WindowControls(windowChrome: windowChrome)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

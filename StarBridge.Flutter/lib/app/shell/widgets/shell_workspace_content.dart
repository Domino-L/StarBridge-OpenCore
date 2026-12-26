import 'package:flutter/widgets.dart';

import '../../../design_system/appearance/appearance_scope.dart';
import '../../../design_system/appearance/shell_frame_backdrop.dart';
import '../../../design_system/appearance/user_backdrop.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../shared/relay_service_banner.dart';

import '../../composition/app_composition.dart';
import '../../composition/global_quiet_ui_composition.dart';
import '../../composition/shell_top_bar_composition.dart';
import '../../feature_registry.dart';
import '../../runtime/example_scene_control.dart';
import '../chrome/shell_chrome_projection.dart';
import '../shell_layout_mode.dart';
import '../shell_navigation_controller.dart';
import 'shell_runtime_notices.dart';
import 'navigation_width_motion.dart';
import 'shell_workspace_frame.dart';

/// 表单为主的页面：用户背景在内容区几乎全压住。
const _quietPages = {'settings', 'overlay-settings', 'account-and-identity'};

class ShellWorkspaceContent extends StatelessWidget {
  const ShellWorkspaceContent({
    required this.composition,
    required this.interaction,
    required this.selected,
    this.titleKey,
    required this.projection,
    required this.mode,
    required this.onSelect,
    this.onPrepareWindow,
    required this.onPrivacy,
    required this.example,
    required this.onRetryConnection,
    required this.onHandleMismatch,
    required this.workspaceAnchor,
    required this.userNavigator,
    required this.navigation,
    required this.rallyBanner,
    required this.sidebar,
    required this.sidebarWidth,
    this.brand,
    super.key,
  });

  final AppComposition composition;
  final NavigationInteraction interaction;
  final FeatureDescriptor selected;
  final String? titleKey;
  final ShellChromeProjection projection;
  final ShellLayoutMode mode;
  final ValueChanged<FeatureDescriptor> onSelect;
  final Future<void> Function(FeatureDescriptor)? onPrepareWindow;
  final VoidCallback onPrivacy;
  final ExampleSceneControl example;
  final Future<void> Function()? onRetryConnection;
  final Future<void> Function()? onHandleMismatch;
  final LayerLink workspaceAnchor;
  final GlobalKey<NavigatorState> userNavigator;
  final ShellNavigationController navigation;
  final Widget rallyBanner;

  /// The sidebar, laid out below the top bar at the left of the page.
  final Widget sidebar;

  /// The room the page leaves for the docked sidebar (animated).
  final double sidebarWidth;
  final Widget? brand;

  @override
  Widget build(BuildContext context) {
    // 12-05 顶栏方案 B：顶栏横跨整个窗口，内容只看窗口宽度；侧栏只在顶栏
    // 下面展开收起。
    final barMode = NavigationCollapseScope.maybeOf(context)?.openMode ?? mode;
    final appearance = AppearanceScope.of(context);
    final backdrop = appearance.frameBackdrop;
    final userBackground = appearance.userBackground;
    final collapse = NavigationCollapseScope.maybeOf(context);
    final frameMode = collapse?.hoverExpanded == true ? barMode : mode;
    return NavigationAnimatedWidth(
      width: frameMode.navigationWidth(context.tokens.density),
      restWidth: sidebarWidth,
      retracting:
          collapse != null && collapse.collapsed && !collapse.hoverExpanded,
      builder: (context, width, _) => Stack(
        fit: StackFit.expand,
        children: [
          if (userBackground != null)
            UserBackdropLayer(
              image: userBackground,
              topBarHeight: context.tokens.density.topBarHeight,
              navigationWidth: width,
              quiet: _quietPages.contains(selected.id),
            )
          else if (backdrop != null)
            ShellFrameBackdropLayer(
              backdrop: backdrop,
              dark: context.tokens.appearanceMode == AppearanceMode.dark,
              topBarHeight: context.tokens.density.topBarHeight,
              navigationWidth: width,
            ),
          Column(
            children: [
              FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: composeShellTopBar(
                  context: context,
                  composition: composition,
                  interaction: interaction,
                  selected: selected,
                  titleKey: titleKey,
                  projection: projection,
                  mode: barMode,
                  onSelect: onSelect,
                  onPrepareWindow: onPrepareWindow,
                  onPrivacy: onPrivacy,
                  brand: brand,
                ),
              ),
              const RelayServiceBanner([RelayService.account]),
              Expanded(
                child: Stack(
                  textDirection: TextDirection.ltr,
                  children: [
                    NavigationWorkspaceInset(
                      left: sidebarWidth,
                      child: ShellFrameWorkspaceClip(
                        enabled: appearance.paintsBehindFrame,
                        navigationWidth: width,
                        windowWidth: MediaQuery.sizeOf(context).width,
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(1),
                          // The rally notice floats over the page area only, as
                          // before the top bar spanned the window.
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Column(
                                children: [
                                  ...shellRuntimeNotices(
                                    composition: composition,
                                    projection: projection,
                                    exampleSceneControl: example,
                                    onRetryConnection: onRetryConnection,
                                    onHandleMismatch: onHandleMismatch,
                                    onOpenPrivacy: onPrivacy,
                                  ),
                                  Expanded(
                                    child: CompositedTransformTarget(
                                      link: workspaceAnchor,
                                      child: composeGlobalQuietSettingsScope(
                                        source: composition.globalQuiet,
                                        child: UserBackdropContentTheme(
                                          child: ShellWorkspaceNavigator(
                                            navigatorKey: userNavigator,
                                            navigation: navigation,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (!example.active)
                                Positioned.fill(child: rallyBanner),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(0),
                        child: sidebar,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

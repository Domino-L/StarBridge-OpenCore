import 'dart:ui' as ui;

import '../../../shared/navigation_open_width.dart';

import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_activation_origin.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../../design_system/appearance/appearance_scope.dart';
import '../../../design_system/appearance/frame_backing.dart';
import '../../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../feature_registry.dart';
import '../shell_layout_mode.dart';
import '../shell_navigation_controller.dart';
import 'navigation_collapse_button.dart';
import 'navigation_item.dart';
import 'navigation_personal_space.dart';
import 'navigation_width_motion.dart';

class StarBridgeNavigationPane extends StatelessWidget {
  const StarBridgeNavigationPane({
    required this.registry,
    required this.mode,
    required this.selected,
    required this.onSelect,
    this.onActivate,
    this.onActivateWithSource,
    this.onPrimaryInteractionFinished,
    this.interaction = NavigationInteraction.keyboard,
    super.key,
  });

  final FeatureRegistry registry;
  final ShellLayoutMode mode;
  final FeatureDescriptor selected;
  final void Function(
    FeatureDescriptor descriptor,
    NavigationInteraction interaction,
  )
  onSelect;

  final Future<bool> Function(FeatureDescriptor)? onActivate;
  final Future<bool> Function(FeatureDescriptor, NavigationInteraction)?
  onActivateWithSource;
  final void Function(FeatureDescriptor, NavigationInteraction)?
  onPrimaryInteractionFinished;
  final NavigationInteraction interaction;

  /// What the sidebar shows: the resting [mode], or open while the pointer
  /// holds it open over the page.
  ShellLayoutMode _shown(BuildContext context) {
    final collapse = NavigationCollapseScope.maybeOf(context);
    return collapse != null && collapse.hoverExpanded
        ? collapse.openMode
        : mode;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final collapse = NavigationCollapseScope.maybeOf(context);
    final floating = collapse?.hoverExpanded ?? false;
    final hasBackdrop = AppearanceScope.of(context).frameBackdrop != null;
    final target = _shown(context);
    final open = collapse?.openMode ?? target;
    final iconWidth = ShellLayoutMode.iconOnly.navigationWidth(tokens.density);
    final openWidth = open.navigationWidth(tokens.density);
    final restWidth = mode.navigationWidth(tokens.density);
    final pane = NavigationAnimatedWidth(
      width: target.navigationWidth(tokens.density),
      // A peek folding back over the page uses the exit timing.
      retracting: collapse != null && collapse.collapsed && !floating,
      restWidth: restWidth,
      builder: (context, width, animating) {
        // Mid-motion the rows keep one layout and fade their labels; they
        // switch to icons once the labels are gone.
        var shown = target;
        var labels = 1.0;
        if (animating && openWidth > iconWidth) {
          final t = ((width - iconWidth) / (openWidth - iconWidth)).clamp(
            0.0,
            1.0,
          );
          const edge = NavigationWidthMotion.labelThreshold;
          shown = t >= edge ? open : ShellLayoutMode.iconOnly;
          labels = shown == ShellLayoutMode.iconOnly
              ? 1.0
              : ((t - edge) / (1 - edge)).clamp(0.0, 1.0);
        }
        final content = _content(context, shown);
        final elevated = floating || (animating && width > restWidth + 0.5);
        return CustomPaint(
          painter: hasBackdrop && elevated
              ? _NavigationOuterShadow(tokens.surfaces.floating.shadows)
              : null,
          child: Container(
            width: width,
            decoration: BoxDecoration(
              color: context.frameSurfaceFill(SurfaceRole.navigation),
              boxShadow: !hasBackdrop && elevated
                  ? tokens.surfaces.floating.shadows
                  : null,
              border: BorderDirectional(
                end: BorderSide(
                  color: tokens.surfaces.navigation.border,
                  width: tokens.stroke.hairline,
                ),
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 节日印花垫在底色和导航项之间，不挡字。
                const AppearanceSurfaceBackdrop(role: SurfaceRole.navigation),
                NavigationMotionClip(
                  layoutWidth: shown.navigationWidth(tokens.density),
                  iconWidth: iconWidth,
                  labelOpacity: labels,
                  clip: animating,
                  // The open content's width: the Container's end border pads it.
                  child: NavigationOpenWidth(
                    width: openWidth - tokens.stroke.hairline,
                    child: content,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    final inside = collapse?.onPointerInside;
    if (inside == null) return pane;
    return MouseRegion(
      onEnter: (_) => inside(true),
      onExit: (_) => inside(false),
      // Keyboard focus inside keeps an unpinned sidebar open after the
      // pointer leaves.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: collapse?.onFocusInside,
        child: pane,
      ),
    );
  }

  Widget _content(BuildContext context, ShellLayoutMode shown) =>
      StarBridgeInteractionRegion(
        child: Builder(
          builder: (context) => AnimatedBuilder(
            animation: Listenable.merge([
              for (final descriptor in registry.all)
                if (descriptor.primaryNavigationSelected != null)
                  descriptor.primaryNavigationSelected!,
            ]),
            builder: (context, _) {
              final destinations = [
                registry.home,
                ...registry.inRegion(NavigationRegion.primary),
                ...registry.inRegion(NavigationRegion.personal),
              ];
              FeatureDescriptor? owner;
              for (final descriptor in destinations) {
                if (descriptor.ownsNavigationSelection(selected)) {
                  owner = descriptor;
                  break;
                }
              }
              return SuiteSideNav.tracked(
                homeId: registry.home.route,
                primaryIds: registry
                    .inRegion(NavigationRegion.primary)
                    .map((d) => d.route)
                    .toList(),
                personalIds: registry
                    .inRegion(NavigationRegion.personal)
                    .map((d) => d.route)
                    .toList(),
                selectedId:
                    owner != null &&
                        (owner.primaryNavigationSelected?.value ?? true)
                    ? owner.route
                    : '',
                changeSource: interaction == NavigationInteraction.keyboard
                    ? InteractionSource.keyboard
                    : InteractionSource.pointer,
                layoutBuilder: (context, layout) =>
                    _layout(context, layout, shown),
              );
            },
          ),
        ),
      );

  Widget _layout(
    BuildContext context,
    SideNavLayout layout,
    ShellLayoutMode mode,
  ) {
    final tokens = context.tokens;
    // The mode key sits on an empty marker so switching modes keeps the
    // rows (and their focus) instead of rebuilding the column.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox.shrink(key: Key('navigation-pane-${mode.name}')),
        // 12-05 顶栏方案 B：品牌移到顶栏最左边，侧栏从顶栏下面开始。
        Expanded(
          // No scrollbar lane: on desktop the shared behavior keeps a 10 px
          // lane at the end, which squeezed the 60 px rail's rows (12-07:
          // collapsed icons drawn tiny / off-centre on Windows only). The
          // list still scrolls by wheel, keyboard and drag.
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: ListView(
              key: layout.viewportKey,
              controller: layout.scrollController,
              padding: EdgeInsets.only(top: tokens.space.sm),
              children: [
                ..._items(context, NavigationRegion.primary, layout, mode),
                for (final descriptor in registry.inRegion(
                  NavigationRegion.primary,
                ))
                  if (descriptor.buildNavigationPanel != null)
                    FrameBacking(
                      role: SurfaceRole.navigation,
                      child: descriptor.buildNavigationPanel!(
                        context,
                        mode == ShellLayoutMode.iconOnly,
                        descriptor.ownsNavigationSelection(selected),
                        () async {
                          return _activateDescriptor(
                            descriptor,
                            currentStarBridgeActivationSource ==
                                    InteractionSource.keyboard
                                ? NavigationInteraction.keyboard
                                : NavigationInteraction.pointer,
                          );
                        },
                      ),
                    ),
              ],
            ),
          ),
        ),
        Divider(height: tokens.stroke.hairline),
        SizedBox(height: tokens.space.xs),
        NavigationPersonalSpace(
          descriptors: registry.inRegion(NavigationRegion.personal).toList(),
          iconOnly: mode == ShellLayoutMode.iconOnly,
          item: (descriptor) => Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.space.sm,
              0,
              tokens.space.sm,
              tokens.space.xs,
            ),
            child: layout.anchor(
              descriptor.route,
              _item(context, descriptor, true, layout, mode: mode),
            ),
          ),
        ),
        Divider(height: tokens.stroke.hairline),
        FrameBacking(
          role: SurfaceRole.navigation,
          child: NavigationSidebarControls(
            iconsOnly: mode == ShellLayoutMode.iconOnly,
          ),
        ),
      ],
    );
  }

  Iterable<Widget> _items(
    BuildContext context,
    NavigationRegion region,
    SideNavLayout layout,
    ShellLayoutMode mode,
  ) sync* {
    final tokens = context.tokens;
    for (final descriptor in registry.inRegion(region)) {
      yield Padding(
        padding: EdgeInsets.symmetric(horizontal: tokens.space.sm),
        child: descriptor.primaryNavigationSelected == null
            ? layout.anchor(
                descriptor.route,
                _item(context, descriptor, true, layout, mode: mode),
              )
            : ValueListenableBuilder<bool>(
                valueListenable: descriptor.primaryNavigationSelected!,
                builder: (context, isPrimary, _) => layout.anchor(
                  descriptor.route,
                  _item(context, descriptor, isPrimary, layout, mode: mode),
                ),
              ),
      );
      yield SizedBox(height: tokens.space.xs);
    }
  }

  Widget _item(
    BuildContext context,
    FeatureDescriptor descriptor,
    bool primary,
    SideNavLayout layout, {
    required ShellLayoutMode mode,
  }) => FrameBacking(
    role: SurfaceRole.navigation,
    child: ShellNavigationItem(
      key: ValueKey(descriptor.route),
      descriptor: descriptor,
      mode: mode,
      selected: primary && descriptor.ownsNavigationSelection(selected),
      focusNode: layout.focusNode(descriptor.route),
      sharedSelection: true,
      instantSelection: interaction == NavigationInteraction.keyboard,
      onPressed: () {
        _activatePrimary(descriptor, NavigationInteraction.pointer, layout);
      },
      onKeyboardPressed: () {
        _activatePrimary(descriptor, NavigationInteraction.keyboard, layout);
      },
      onPrevious: () => _move(layout, descriptor, -1),
      onNext: () => _move(layout, descriptor, 1),
    ),
  );

  Future<void> _activatePrimary(
    FeatureDescriptor descriptor,
    NavigationInteraction interaction,
    SideNavLayout layout,
  ) async {
    if (interaction == NavigationInteraction.keyboard) layout.finishMotion();
    final landing = descriptor.onPrimaryNavigation;
    if (landing == null) {
      onSelect(descriptor, interaction);
      return;
    }
    if (!await _activateDescriptor(descriptor, interaction)) return;
    await runStarBridgeActivation(
      interaction == NavigationInteraction.keyboard
          ? InteractionSource.keyboard
          : InteractionSource.pointer,
      () async {
        await landing();
        onPrimaryInteractionFinished?.call(
          descriptor,
          currentStarBridgeActivationSource == InteractionSource.keyboard
              ? NavigationInteraction.keyboard
              : NavigationInteraction.pointer,
        );
      },
    );
  }

  Future<bool> _activateDescriptor(
    FeatureDescriptor descriptor,
    NavigationInteraction interaction,
  ) async {
    if (onActivateWithSource != null) {
      return onActivateWithSource!(descriptor, interaction);
    }
    if (onActivate != null) return onActivate!(descriptor);
    onSelect(descriptor, interaction);
    return true;
  }

  void _move(SideNavLayout layout, FeatureDescriptor current, int delta) {
    // Home is the brand in the top bar now, outside the sidebar's rows.
    final destinations = [
      ...registry.inRegion(NavigationRegion.primary),
      ...registry.inRegion(NavigationRegion.personal),
    ];
    final currentIndex = destinations.indexOf(current);
    final targetIndex = (currentIndex + delta).clamp(
      0,
      destinations.length - 1,
    );
    if (targetIndex == currentIndex) {
      return;
    }
    layout.focus(destinations[targetIndex].route);
    _activatePrimary(
      destinations[targetIndex],
      NavigationInteraction.keyboard,
      layout,
    );
  }
}

/// 透明外框不能透出 BoxDecoration 画在矩形内部的整块阴影。
/// 只裁掉阴影内部；窗口背景仍由外壳绘制，页面由 ShellFrameWorkspaceClip 遮挡。
class _NavigationOuterShadow extends CustomPainter {
  const _NavigationOuterShadow(this.shadows);

  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect, clipOp: ui.ClipOp.difference, doAntiAlias: false);
    for (final shadow in shadows) {
      canvas.drawRect(
        rect.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NavigationOuterShadow oldDelegate) =>
      oldDelegate.shadows != shadows;
}

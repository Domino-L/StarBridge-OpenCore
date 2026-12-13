import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_native_icon_action.dart';
import '../../../design_system/surfaces/slanted_border.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../feature_registry.dart';
import '../../localization/app_strings.dart';
import '../chrome/shell_chrome_projection.dart';
import '../shell_layout_mode.dart';
import '../social_window_access.dart';
import 'account_menu.dart';
import 'attention_badge.dart';
import 'navigation_prefetch.dart';
import 'window_prepare_intent.dart';

class TopBarActions extends StatelessWidget {
  const TopBarActions({
    required this.descriptors,
    required this.accountMenuDestinations,
    required this.projection,
    required this.mode,
    required this.onSelect,
    this.onPrepareWindow,
    required this.onAccountLogin,
    required this.onAccountLogout,
    required this.onAccountIssueAction,
    this.onAuthorizationUpgrade,
    this.sharingIndicator,
    this.pointsIndicator,
    this.quietIndicator,
    this.accountWallpaperId,
    this.accountWallpaperBuilder,
    super.key,
  });

  final List<FeatureDescriptor> descriptors;
  final List<FeatureDescriptor> accountMenuDestinations;
  final ShellChromeProjection projection;
  final ShellLayoutMode mode;
  final ValueChanged<FeatureDescriptor> onSelect;
  final Future<void> Function(FeatureDescriptor)? onPrepareWindow;
  final VoidCallback onAccountLogin;
  final VoidCallback onAccountLogout;
  final VoidCallback onAccountIssueAction;
  final VoidCallback? onAuthorizationUpgrade;
  final Widget? sharingIndicator;

  /// Citizen points capsule, left of the icon cluster (D205).
  final Widget? pointsIndicator;
  final Widget? quietIndicator;
  final ValueListenable<String>? accountWallpaperId;
  final Widget Function(String? id)? accountWallpaperBuilder;

  @override
  Widget build(BuildContext context) {
    final points = pointsIndicator;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (points != null) ...[
          points,
          SizedBox(width: context.tokens.space.xs),
        ],
        ?quietIndicator,
        _TopActionCluster(
          descriptors: descriptors,
          projection: projection,
          onSelect: onSelect,
          onPrepareWindow: onPrepareWindow,
        ),
        const TopBarDivider(),
        _AccountConsole(
          children: [
            AccountMenu(
              wallpaperId: accountWallpaperId,
              wallpaperBuilder: accountWallpaperBuilder,
              destinations: accountMenuDestinations,
              projection: projection,
              expanded: mode == ShellLayoutMode.wide,
              onSelect: onSelect,
              onLogin: onAccountLogin,
              onLogout: onAccountLogout,
              onIssueAction: onAccountIssueAction,
              onAuthorizationUpgrade: onAuthorizationUpgrade,
            ),
            ?sharingIndicator,
          ],
        ),
      ],
    );
  }
}

/// Faint backing behind the account and sharing controls whose left edge
/// leans like the wordmark (待办 58 定稿); the right edge stays square.
class _AccountConsole extends StatelessWidget {
  const _AccountConsole({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 定稿：底板占满顶栏可用高度（R1 P1-3）。高度不受限时（单独挂载）跟随
    // 内容高度（文字放大时账号行会变高），不固定成控件高度。
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxHeight.isFinite;
        // Unbounded: the content can grow up to the top bar's height (the
        // account row is clamped there), so reserve that deepest lean (R2 P1-3).
        final run = starBridgeSlantRun(
          bounded ? constraints.maxHeight : tokens.density.topBarHeight,
        );
        return SizedBox(
          height: bounded ? constraints.maxHeight : null,
          child: DecoratedBox(
            key: const Key('top-account-console'),
            decoration: ShapeDecoration(
              color: tokens.colors.textPrimary.withValues(alpha: 0.045),
              shape: const SlantedBorder(leftOnly: true),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: run + tokens.space.xs,
                end: tokens.space.xs,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        );
      },
    );
  }
}

class _TopActionCluster extends StatelessWidget {
  const _TopActionCluster({
    required this.descriptors,
    required this.projection,
    required this.onSelect,
    this.onPrepareWindow,
  });

  final List<FeatureDescriptor> descriptors;
  final ShellChromeProjection projection;
  final ValueChanged<FeatureDescriptor> onSelect;
  final Future<void> Function(FeatureDescriptor)? onPrepareWindow;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Plain icons (QualityPass ⑦ A): no boxed group and no dividers between
    // them; hover/focus still light each button. Hit area is unchanged.
    return SizedBox(
      key: const Key('top-action-cluster'),
      height: tokens.density.controlHeight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < descriptors.length; index++) ...[
            if (index > 0) SizedBox(width: tokens.space.xxs),
            _action(descriptors[index]),
          ],
        ],
      ),
    );
  }

  int _attentionCount(FeatureDescriptor descriptor) {
    return switch (descriptor.icon) {
      StarBridgeIconSemantic.friends => projection.friendAttentionCount,
      StarBridgeIconSemantic.notifications => projection.notificationCount,
      _ => 0,
    };
  }

  Widget _action(FeatureDescriptor descriptor) {
    Widget button(int value) => _TopIconButton(
      count: value,
      descriptor: descriptor,
      disabledReasonKey: socialWindowDisabledReason(
        descriptor.route,
        projection,
      ),
      onPressed: () => onSelect(descriptor),
      prepareWindow: onPrepareWindow == null
          ? null
          : () => onPrepareWindow!(descriptor),
    );
    final count = descriptor.attentionCount;
    if (count == null) {
      return button(_attentionCount(descriptor));
    }
    return ValueListenableBuilder<int>(
      valueListenable: count,
      builder: (context, value, child) => button(value),
    );
  }
}

/// Thin rule between the title bar's groups (selector, icons, account),
/// leaning like the wordmark. Low contrast; it separates without boxing.
class TopBarDivider extends StatelessWidget {
  const TopBarDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tokens.space.xs),
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.skewX(-starBridgeSlantDegrees * math.pi / 180),
        child: SizedBox(
          width: tokens.stroke.hairline,
          // 定稿 26 px：控件高 40 减去 md 间距 14（R1 P1-3）。
          height: tokens.density.controlHeight - tokens.space.md,
          child: ColoredBox(color: tokens.surfaces.chrome.border),
        ),
      ),
    );
  }
}

class _TopIconButton extends StatelessWidget {
  const _TopIconButton({
    required this.descriptor,
    required this.onPressed,
    required this.count,
    this.prepareWindow,
    this.disabledReasonKey,
  });

  final FeatureDescriptor descriptor;
  final int count;
  final VoidCallback onPressed;
  final Future<void> Function()? prepareWindow;
  final String? disabledReasonKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final reason = disabledReasonKey;
    final enabled = reason == null;
    final label = [
      strings.text(descriptor.labelKey),
      if (reason != null) strings.text(reason),
    ].join('\n');
    return WindowPrepareIntent(
      prepare: enabled ? prepareWindow : null,
      child: NavigationPrefetch(
        prepare: enabled ? descriptor.prefetch : null,
        child: StarBridgeNativeIconAction(
          controlKey: ValueKey('top-action-${descriptor.id}'),
          onActivate: enabled ? (_) => onPressed() : null,
          focusWhenDisabled: true,
          label: label,
          semanticLabel: count > 0 ? '$label\n$count' : label,
          style: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(
              Size.square(
                tokens.density.controlHeight - tokens.stroke.strong * 2,
              ),
            ),
            shape: const WidgetStatePropertyAll(SlantedBorder()),
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return BorderSide(
                  color: tokens.colors.focusRing,
                  width: tokens.stroke.focusWidth,
                );
              }
              return BorderSide.none;
            }),
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)) {
                return tokens.surfaces.selected.fill;
              }
              return Colors.transparent;
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return tokens.colors.textDisabled;
              }
              return states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)
                  ? tokens.colors.accent
                  : tokens.colors.textSecondary;
            }),
            overlayColor: WidgetStatePropertyAll(
              tokens.colors.accent.withValues(alpha: 0.10),
            ),
          ),
          icon: AttentionBadge(
            key: ValueKey('activity-${descriptor.id}'),
            count: count,
            child: StarBridgeIcon(descriptor.icon, size: tokens.icons.medium),
          ),
        ),
      ),
    );
  }
}

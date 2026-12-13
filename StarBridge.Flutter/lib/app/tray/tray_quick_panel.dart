import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../design_system/appearance/appearance_scope.dart';
import '../../design_system/brand/brand_lockup.dart';
import '../../design_system/brand/brand_lockup_spec.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_native_icon_action.dart';
import 'tray_quick_panel_copy.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'tray_now_row.dart';
import 'tray_person_row.dart';
import 'tray_presence_segments.dart';
import '../presence/manual_presence.dart';

enum TrayRuntimeState { running, background, unavailable }

enum TrayOverlayState {
  enabled,
  disabled,
  opening,
  unavailable,
  graphicsUnsupported,
}

/// Host-projected facts only. No guessed identity, scene or version defaults.
class TrayQuickPanelState {
  const TrayQuickPanelState({
    this.runtime = TrayRuntimeState.unavailable,
    this.overlay = TrayOverlayState.unavailable,
    this.version,
    this.scene,
    this.person,
    this.now,
  });
  final TrayRuntimeState runtime;
  final TrayOverlayState overlay;
  final String? version, scene;

  /// 0.7.4 tray B: null hides the row (never a guessed placeholder).
  final TrayPerson? person;
  final TrayNowItem? now;
}

/// Content for the tray surface, not a second engine or a native-window owner.
/// Integration must provide dismiss/restore/exit and authenticated overlay actions.
class TrayQuickPanel extends StatefulWidget {
  const TrayQuickPanel({
    required this.state,
    required this.onDismiss,
    this.chromeProjection,
    this.manualPresence,
    this.onOpen,
    this.onOverlaySettings,
    this.onToggleOverlay,
    this.onExit,
    this.onOpenNow,
    this.logoKey,
    this.quietRow,
    super.key,
  });
  final TrayQuickPanelState state;
  final Key? logoKey;
  final Widget? quietRow;
  final ValueListenable<ShellChromeProjection>? chromeProjection;
  final ManualPresenceController? manualPresence;
  final VoidCallback onDismiss;
  final Future<void> Function()? onOpen,
      onOverlaySettings,
      onToggleOverlay,
      onExit,
      onOpenNow;
  @override
  State<TrayQuickPanel> createState() => _TrayQuickPanelState();
}

class _TrayQuickPanelState extends State<TrayQuickPanel> {
  /// 主按钮上的星标：节日期间换成节日版，其余时候是平时的星标图标。
  Widget _openStar(BuildContext context, double size) {
    final mark = AppearanceScope.of(context).mark;
    if (mark == null) {
      return StarBridgeIcon(StarBridgeIconSemantic.home, size: size);
    }
    return Image.asset(
      mark.resolve(
        surfaceBrightness: Brightness.dark,
        physicalSize: size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1),
      ),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
    );
  }

  bool _busy = false;
  bool _failed = false;
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      // Do not release the guard on a timeout: late native actions may still run.
      await action();
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    String t(String key) => trayQuickPanelText(context, key);
    final state = widget.state;
    VoidCallback? guarded(Future<void> Function()? action) =>
        _busy || action == null ? null : () => _run(action);
    ValueChanged<InteractionSource>? activation(VoidCallback? run) =>
        run == null ? null : (_) => run();
    final gap = SizedBox(height: tokens.space.sm);
    // 0.7.4 TODO 24, tray B quick card (user 11-20 "托盘b不错"): header,
    // person, three presence choices, overlay switch, "now" (the update row
    // is a later item of its own, 调度 11-22), then
    // open / overlay settings / quit. Rows without confirmed facts are left
    // out; "连接待确认" is never shown (10-22 rule).
    // Material's inherited text style has a separate implicit fade. Resolve
    // this panel's base text from the live theme so reduced motion settles
    // with that theme, without waiting for Scaffold's text tween.
    final toggle =
        state.overlay == TrayOverlayState.unavailable ||
            state.overlay == TrayOverlayState.graphicsUnsupported
        ? null
        : guarded(widget.onToggleOverlay);
    return DefaultTextStyle(
      style: theme.textTheme.bodyMedium!,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
        },
        child: Focus(
          autofocus: true,
          child: SizedBox(
            width: 336,
            child: StarBridgeSurface(
              role: SurfaceRole.floating,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: BrandLockup(
                              key: widget.logoKey,
                              scale: BrandLockupScale.navigationExpanded,
                              scm: ScmLockupPlacement.left,
                            ),
                          ),
                        ),
                        if (state.version case final version?)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 104),
                            child: Text(
                              version,
                              key: const Key('tray-version'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.colors.textSecondary,
                              ),
                            ),
                          ),
                        StarBridgeNativeIconAction(
                          controlKey: const Key('tray-close'),
                          label: t('close'),
                          onActivate: (_) => widget.onDismiss(),
                          icon: const StarBridgeIcon(
                            StarBridgeIconSemantic.windowClose,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 1),
                    gap,
                    if (state.person case final person?) ...[
                      TrayPersonRow(person: person),
                      gap,
                    ],
                    if (widget.manualPresence case final presence?) ...[
                      TrayPresenceSegments(controller: presence),
                      gap,
                    ],
                    StarBridgeSwitch.tile(
                      controlKey: const Key('tray-overlay-switch'),
                      value:
                          state.overlay == TrayOverlayState.enabled ||
                          state.overlay == TrayOverlayState.opening,
                      label: t('overlay'),
                      subtitle: switch (state.overlay) {
                        TrayOverlayState.opening => t('overlay.opening'),
                        TrayOverlayState.graphicsUnsupported => t(
                          'overlay.graphicsUnsupported',
                        ),
                        TrayOverlayState.unavailable => t(
                          'overlay.unavailable',
                        ),
                        _ => null,
                      },
                      onChanged: toggle == null ? null : (_) => toggle(),
                    ),
                    ?widget.quietRow,
                    if (state.now case final now?) ...[
                      gap,
                      TrayNowRow(item: now, onOpen: guarded(widget.onOpenNow)),
                    ],
                    SizedBox(height: tokens.space.md),
                    Row(
                      children: [
                        Expanded(
                          child: StarBridgeActionButton(
                            controlKey: const Key('tray-open'),
                            // The tray's main action keeps its accent fill.
                            kind: StarBridgeActionKind.primary,
                            semanticLabel: t('open'),
                            onActivate: activation(guarded(widget.onOpen)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _openStar(context, tokens.icons.small),
                                SizedBox(width: tokens.space.xs),
                                Flexible(child: Text(t('open'))),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(width: tokens.space.xs),
                        StarBridgeNativeIconAction(
                          controlKey: const Key('tray-settings'),
                          label: t('settings'),
                          onActivate: activation(
                            guarded(widget.onOverlaySettings),
                          ),
                          icon: const StarBridgeIcon(
                            StarBridgeIconSemantic.settings,
                          ),
                        ),
                        StarBridgeActionButton(
                          controlKey: const Key('tray-exit'),
                          kind: StarBridgeActionKind.quiet,
                          semanticLabel: t('exit'),
                          onActivate: activation(guarded(widget.onExit)),
                          child: Text(
                            t('exit'),
                            style: TextStyle(
                              color: tokens.colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_busy)
                      Text(t('busy'), style: theme.textTheme.bodySmall),
                    if (_failed)
                      Text(
                        t('failed'),
                        style: TextStyle(color: tokens.colors.danger),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

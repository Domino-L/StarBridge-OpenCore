import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'overlay_source_menu.dart';
import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_snack_bar.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/surfaces/slanted_border.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../chrome/shell_chrome_port.dart';
import '../chrome/shell_chrome_projection.dart';
import '../chrome/overlay_source_labels.dart';
import '../shell_layout_mode.dart';

class OverlaySceneSelector extends StatelessWidget {
  const OverlaySceneSelector({
    required this.projection,
    required this.port,
    required this.mode,
    super.key,
  });

  final OverlaySceneProjection projection;
  final ShellChromePort port;
  final ShellLayoutMode mode;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _build(context, box.maxWidth));

  Widget _build(BuildContext context, double maxWidth) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    // 12-04: a wide account chip can leave this slot too narrow for the
    // label; the Debug build then drew an overflow strip over it. Below room
    // for the lens, about two characters and the arrow, show the lens alone,
    // as the compact layout does; the tooltip still names the source.
    final wide =
        mode == ShellLayoutMode.wide &&
        maxWidth >=
            2 * (tokens.space.sm + tokens.space.xs) +
                tokens.icons.large +
                2 * tokens.space.xs +
                tokens.density.controlHeight +
                tokens.icons.small;
    final label = overlaySourceLabel(projection, strings);
    final lockedReason = projection.fallbackReasonKey == null
        ? strings.text(overlaySourceHint(projection))
        : strings.text(projection.fallbackReasonKey!);
    final tooltip = projection.fallbackReasonKey == null
        ? '$label\n${strings.text(overlaySourceHint(projection))}'
        : strings.text(projection.fallbackReasonKey!);
    final primaryStyle = Theme.of(context).textTheme.labelLarge;
    final secondaryStyle = Theme.of(context).textTheme.labelMedium
        ?.copyWith(height: 1);
    final subtitle = strings.text('top.overlayScene');
    double lineHeight(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        maxLines: 1,
      )..layout();
      try {
        return painter.height;
      } finally {
        painter.dispose();
      }
    }

    // The chrome owns a fixed-height slot. Keep the selected source at the
    // user's font size; only omit the constant subtitle when both lines do not
    // fit. Do not scale text down or enlarge/reflow the whole title bar.
    final showSubtitle =
        lineHeight(label, primaryStyle) +
            lineHeight(subtitle, secondaryStyle) <=
        tokens.density.controlHeight - 2 * tokens.space.xxs;
    final primaryLabel = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: primaryStyle,
    );

    // 待办 58 定稿：信息来源改成和字标同角度的斜切底块。
    const controlShape = SlantedBorder();
    return StarBridgeTooltip(
      message: tooltip,
      consumeEscape: false,
      child: OverlaySourceMenu(
        projection: projection,
        onSelected: port.selectOverlayScene,
        triggerBuilder: (context, controller, focus, toggle) {
          // 定稿：菜单打开时触发按钮保持斜切高亮（R1 P1-1）。
          final open = controller.isOpen;
          final trigger = StarBridgeActionButton(
            controlKey: const Key('overlay-scene-selector'),
            focusNode: focus,
            onActivate: projection.canChange ? toggle : null,
            minHeight: tokens.density.controlHeight,
            nativeStyle: ButtonStyle(
              minimumSize: WidgetStatePropertyAll(
                Size(
                  tokens.density.controlHeight,
                  tokens.density.controlHeight,
                ),
              ),
              maximumSize: WidgetStatePropertyAll(
                Size(
                  wide ? double.infinity : tokens.density.controlHeight,
                  tokens.density.controlHeight,
                ),
              ),
              padding: WidgetStatePropertyAll(
                wide
                    ? EdgeInsetsDirectional.fromSTEB(
                        tokens.space.sm + tokens.space.xs,
                        tokens.space.xxs,
                        tokens.space.sm + tokens.space.xs,
                        tokens.space.xxs,
                      )
                    : EdgeInsets.zero,
              ),
              shape: const WidgetStatePropertyAll(controlShape),
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (open ||
                    states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.focused)) {
                  return tokens.surfaces.selected.fill;
                }
                return tokens.colors.textPrimary.withValues(alpha: 0.05);
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                return states.contains(WidgetState.disabled)
                    ? tokens.colors.textDisabled
                    : tokens.colors.textPrimary;
              }),
              side: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.focused)) {
                  return BorderSide(
                    color: tokens.colors.focusRing,
                    width: tokens.stroke.focusWidth,
                  );
                }
                return BorderSide.none;
              }),
              overlayColor: WidgetStatePropertyAll(
                tokens.colors.accent.withValues(alpha: 0.10),
              ),
              elevation: const WidgetStatePropertyAll(0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SceneLens(enabled: projection.canChange),
                if (wide) ...[
                  SizedBox(width: tokens.space.xs),
                  Flexible(
                    child: showSubtitle
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              primaryLabel,
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                softWrap: false,
                                style: secondaryStyle,
                              ),
                            ],
                          )
                        : primaryLabel,
                  ),
                  SizedBox(width: tokens.space.xs),
                  StarBridgeIcon(
                    StarBridgeIconSemantic.menuDown,
                    size: tokens.icons.small,
                    color: projection.canChange
                        ? tokens.colors.textSecondary
                        : tokens.colors.textDisabled,
                  ),
                ],
              ],
            ),
          );
          if (projection.canChange) return trigger;
          // A locked source stays a grey, disabled control, but a click, or
          // Enter/Space on the focused control, answers with the reason (反馈
          // 4). Readers hear it as the menu's hint; switching stays off.
          void explain(InteractionSource source) => showStarBridgeSnackBar(
            context,
            SnackBar(content: Text(lockedReason)),
            source: source,
          );
          return FocusableActionDetector(
            key: const Key('overlay-scene-selector-locked'),
            mouseCursor: SystemMouseCursors.basic,
            // Closer than the anchor's own Enter/Space toggle shortcuts.
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  explain(InteractionSource.keyboard);
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => explain(InteractionSource.pointer),
              child: _LockedFocusFrame(child: trigger),
            ),
          );
        },
      ),
    );
  }
}

/// The locked trigger is a Tab stop of its own; show the slanted keyboard
/// focus frame on it like the live trigger (review P1-3).
class _LockedFocusFrame extends StatefulWidget {
  const _LockedFocusFrame({required this.child});

  final Widget child;

  @override
  State<_LockedFocusFrame> createState() => _LockedFocusFrameState();
}

class _LockedFocusFrameState extends State<_LockedFocusFrame> {
  // Retain before listening: the first retain can flip the shared value.
  @override
  void initState() {
    super.initState();
    KeyboardModality.retain();
    KeyboardModality.listenable.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    KeyboardModality.listenable.removeListener(_changed);
    KeyboardModality.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Focus.of rebuilds this on focus changes.
    final focused = Focus.of(context).hasFocus;
    final tokens = context.tokens;
    return Semantics(
      focused: focused,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: SlantedBorder(
            side: focused && KeyboardModality.showsFocus
                ? BorderSide(
                    color: tokens.colors.focusRing,
                    width: tokens.stroke.focusWidth,
                  )
                : BorderSide.none,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _SceneLens extends StatelessWidget {
  const _SceneLens({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: tokens.icons.large,
      height: tokens.icons.large,
      alignment: Alignment.center,
      child: StarBridgeIcon(
        // User 11-28: the overlay's own icon, so the choice reads as the
        // overlay's source (“图标文字都改吧”).
        StarBridgeIconSemantic.overlay,
        size: tokens.icons.small,
        color: enabled ? tokens.colors.accent : tokens.colors.textDisabled,
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../design_system/controls/semantic_action_style.dart';
import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_native_icon_action.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../../runtime/example_scene_control.dart';
import '../shell_layout_mode.dart';

class ExampleSceneButton extends StatelessWidget {
  const ExampleSceneButton({
    required this.control,
    required this.mode,
    super.key,
  });

  final ExampleSceneControl control;
  final ShellLayoutMode mode;

  @override
  Widget build(BuildContext context) {
    final onToggle = control.onToggle;
    if (!control.visible || onToggle == null) {
      return const SizedBox.shrink();
    }
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final tooltip = strings.text(
      control.active ? 'exampleScene.exit' : 'exampleScene.open',
    );
    final foreground = control.active
        ? tokens.colors.warning
        : tokens.colors.textSecondary;
    final background = control.active
        ? tokens.colors.warningSoft
        : tokens.surfaces.status.fill;
    final side = BorderSide(
      color: control.active
          ? tokens.colors.warning
          : tokens.surfaces.status.border,
      width: tokens.stroke.regular,
    );
    final controlKey = Key(
      control.active ? 'example-scene-exit' : 'example-scene-open',
    );
    final style = ButtonStyle(
      foregroundColor: WidgetStatePropertyAll(foreground),
      backgroundColor: WidgetStatePropertyAll(background),
      side: WidgetStatePropertyAll(side),
    );
    final icon = StarBridgeIcon(
      StarBridgeIconSemantic.scene,
      size: tokens.icons.small,
      color: foreground,
    );

    if (mode == ShellLayoutMode.iconOnly) {
      return StarBridgeNativeIconAction(
        controlKey: controlKey,
        label: tooltip,
        onActivate: (_) => onToggle(),
        style: style,
        icon: icon,
      );
    }

    final label = strings.text(
      control.active
          ? 'exampleScene.exit'
          : mode == ShellLayoutMode.compact
          ? 'exampleScene.compact'
          : 'exampleScene.open',
    );
    return StarBridgeTooltip(
      message: tooltip,
      child: StarBridgeActionButton(
        controlKey: controlKey,
        kind: StarBridgeActionKind.secondary,
        tone: control.active ? ActionTone.warning : null,
        onActivate: (_) => onToggle(),
        minHeight: tokens.density.controlHeight,
        nativeStyle: style.copyWith(
          minimumSize: WidgetStatePropertyAll(
            Size(0, tokens.density.controlHeight),
          ),
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: tokens.space.md),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [icon, SizedBox(width: tokens.space.xs), Text(label)],
        ),
      ),
    );
  }
}

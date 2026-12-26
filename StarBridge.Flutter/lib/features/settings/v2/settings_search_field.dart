import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/localization/app_strings.dart';
import '../../../design_system/icons/standard_icon.dart';
import '../../../design_system/interaction/starbridge_icon_action.dart';
import '../../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';

/// Rail search box (36 high). Ctrl F focuses it; Esc clears it.
class SettingsSearchField extends StatelessWidget {
  const SettingsSearchField({
    required this.controller,
    required this.focusNode,
    this.onSubmitted,
    this.handleEscape = true,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool handleEscape;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final strings = AppStrings.of(context);
    return CallbackShortcuts(
      bindings: {
        if (handleEscape)
          const SingleActivator(LogicalKeyboardKey.escape): controller.clear,
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focusNode]),
        builder: (context, _) {
          final active = focusNode.hasFocus || controller.text.isNotEmpty;
          return Container(
            height: 36,
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.space.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: tokens.shape.small,
              border: Border.all(
                color: active ? tokens.colors.accent : theme.dividerColor,
              ),
            ),
            child: Row(
              children: [
                StandardIcon(
                  StandardIconSemantic.search,
                  size: 18,
                  color: tokens.colors.textSecondary,
                ),
                SizedBox(width: tokens.space.xs),
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const Key('settings-search-field'),
                    contextMenuBuilder: starBridgeTextContextMenu,
                    controller: controller,
                    focusNode: focusNode,
                    onSubmitted: onSubmitted,
                    textInputAction: TextInputAction.search,
                    style: theme.textTheme.bodyMedium,
                    // The box above is the frame; the field itself draws none.
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      hintText: strings.text('settings.search.hint'),
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.colors.textSecondary,
                      ),
                    ),
                  ),
                ),
                if (controller.text.isEmpty)
                  // Long translations must not push the box open; the hint
                  // shrinks and is cut off before the field does.
                  Flexible(
                    child: ExcludeSemantics(
                      child: Text(
                        strings.text('settings.search.shortcut'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.colors.textDisabled,
                        ),
                      ),
                    ),
                  )
                else
                  StarBridgeIconAction(
                    controlKey: const Key('settings-search-clear'),
                    label: strings.text('settings.search.clear'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    onActivate: (_) => controller.clear(),
                    icon: StandardIcon(
                      StandardIconSemantic.close,
                      size: 16,
                      color: tokens.colors.textSecondary,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../../design_system/interaction/starbridge_action_button.dart';
import '../../../../design_system/interaction/starbridge_action_row.dart';
import '../../../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../../../design_system/tokens/starbridge_tokens.dart';
import '../../../../platform/window/menu_external_browser_preferences.dart';
import '../../menu_overlay_locale.dart';

/// The choice the first browser open asks for once (D346 option A).
final class MenuBrowserChoice {
  const MenuBrowserChoice(this.mode, {required this.remember});
  final MenuExternalBrowserMode mode;
  final bool remember;
}

/// "Where should web pages open?" — asked once, the recommended default
/// browser window preselected and "remember" ticked (user principle:
/// frictionless defaults, wide customization). Only reports the choice; the
/// caller saves it and opens the page.
class MenuBrowserChoicePrompt extends StatefulWidget {
  const MenuBrowserChoicePrompt({required this.onChosen, super.key});
  final ValueChanged<MenuBrowserChoice> onChosen;

  @override
  State<MenuBrowserChoicePrompt> createState() =>
      _MenuBrowserChoicePromptState();
}

class _MenuBrowserChoicePromptState extends State<MenuBrowserChoicePrompt> {
  var _mode = MenuExternalBrowserMode.external;
  var _remember = true;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    String text(String key) =>
        menuText(context, 'menu.overlay.externalBrowser.$key');
    // The visible title already names the group; no second spoken label.
    return Semantics(
      container: true,
      child: RadioGroup<MenuExternalBrowserMode>(
        groupValue: _mode,
        onChanged: (value) {
          if (value != null) setState(() => _mode = value);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text('choiceTitle'), style: theme.textTheme.titleSmall),
            SizedBox(height: t.space.sm),
            _ChoiceRow(
              key: const Key('menu-browser-choice-builtin'),
              value: MenuExternalBrowserMode.builtin,
              selected: _mode == MenuExternalBrowserMode.builtin,
              name: text('choiceBuiltin'),
              detail: text('choiceBuiltinDetail'),
              onTap: () =>
                  setState(() => _mode = MenuExternalBrowserMode.builtin),
            ),
            SizedBox(height: t.space.xs),
            _ChoiceRow(
              key: const Key('menu-browser-choice-external'),
              value: MenuExternalBrowserMode.external,
              selected: _mode == MenuExternalBrowserMode.external,
              name: text('choiceExternal'),
              detail: text('choiceExternalDetail'),
              recommended: text('recommended'),
              onTap: () =>
                  setState(() => _mode = MenuExternalBrowserMode.external),
            ),
            SizedBox(height: t.space.xs),
            StarBridgeCheckboxTile(
              controlKey: const Key('menu-browser-choice-remember'),
              value: _remember,
              label: text('remember'),
              onChanged: (value) => setState(() => _remember = value),
            ),
            SizedBox(height: t.space.sm),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: StarBridgeActionButton(
                controlKey: const Key('menu-browser-choice-confirm'),
                kind: StarBridgeActionKind.primary,
                onActivate: (_) => widget.onChosen(
                  MenuBrowserChoice(_mode, remember: _remember),
                ),
                child: Text(text('confirm')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.value,
    required this.selected,
    required this.name,
    required this.detail,
    required this.onTap,
    this.recommended,
    super.key,
  });
  final MenuExternalBrowserMode value;
  final bool selected;
  final String name, detail;
  final String? recommended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: t.colors.textSecondary,
    );
    return Material(
      color: t.surfaces.raised.fill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.shape.radiusSmall),
        side: BorderSide(
          color: selected ? t.colors.accent : t.surfaces.raised.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: StarBridgeActionRow(
        inheritContentStyle: true,
        semanticSelected: selected,
        onActivate: (_, _) => onTap(),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            end: t.space.md,
            top: t.space.xxs,
            bottom: t.space.xxs,
          ),
          child: Row(
            children: [
              Radio<MenuExternalBrowserMode>(value: value),
              Expanded(
                child: Wrap(
                  spacing: t.space.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: theme.textTheme.bodyMedium),
                    Text(detail, style: small),
                    if (recommended case final label?)
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: t.space.xs),
                        decoration: BoxDecoration(
                          color: t.colors.accentSoft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          label,
                          style: small?.copyWith(
                            color: t.colors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

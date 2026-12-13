import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../tokens/starbridge_tokens.dart';

/// Right-click menu of text fields and selectable text (context menu step 6,
/// user D115), in the shared menu's look: 剪切 / 复制 / 粘贴 / 全选 with their
/// Ctrl shortcuts; read-only text offers 复制 / 全选; a password field never
/// offers 剪切 or 复制. Availability and every action are Flutter's own
/// ([EditableTextState.contextMenuButtonItems]); an action Flutter does not
/// offer right now is greyed.
///
/// The menu never takes focus, like Flutter's own: a text field that loses
/// focus disposes its selection overlay, menu included, and the selection the
/// menu acts on. Esc and outside taps close it through the field itself.
///
/// Use as `contextMenuBuilder: starBridgeTextContextMenu` on every
/// [TextField], [TextFormField] and [SelectableText]
/// (test/architecture guards it).
Widget starBridgeTextContextMenu(
  BuildContext context,
  EditableTextState editableTextState,
) {
  // The field's own context: the menu builds in the overlay, above any scope
  // placed around the field.
  if (!StarBridgeTextMenuScope.enabledOf(editableTextState.context)) {
    return AdaptiveTextSelectionToolbar.editableText(
      editableTextState: editableTextState,
    );
  }
  final field = editableTextState.widget;
  // Flutter reads the clipboard only as the menu opens; take the items again
  // once it knows, so 粘贴 is not left greyed after an in-app copy (R1 P2-2).
  return ListenableBuilder(
    listenable: editableTextState.clipboardStatus,
    builder: (_, _) => StarBridgeTextMenu(
      anchor: editableTextState.contextMenuAnchors.primaryAnchor,
      items: editableTextState.contextMenuButtonItems,
      editable: !field.readOnly,
      obscured: field.obscureText,
    ),
  );
}

/// The same menu for a [SelectionArea]: 复制 / 全选.
Widget starBridgeSelectionContextMenu(
  BuildContext context,
  SelectableRegionState selectableRegionState,
) {
  if (!StarBridgeTextMenuScope.enabledOf(selectableRegionState.context)) {
    return AdaptiveTextSelectionToolbar.selectableRegion(
      selectableRegionState: selectableRegionState,
    );
  }
  return StarBridgeTextMenu(
    anchor: selectableRegionState.contextMenuAnchors.primaryAnchor,
    items: selectableRegionState.contextMenuButtonItems,
    editable: false,
    obscured: false,
  );
}

/// Turns the shared text menu off below it: Flutter's own menu shows instead.
/// The in-game menu overlay engine sets this at its root (plan 3.5, D112), so
/// pages it shares with the client keep their menus there unchanged.
class StarBridgeTextMenuScope extends InheritedWidget {
  const StarBridgeTextMenuScope({
    required this.enabled,
    required super.child,
    super.key,
  });

  final bool enabled;

  static bool enabledOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<StarBridgeTextMenuScope>()
          ?.enabled ??
      true;

  @override
  bool updateShouldNotify(StarBridgeTextMenuScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// The menu panel at [anchor] (the pointer), one row per action.
class StarBridgeTextMenu extends StatelessWidget {
  const StarBridgeTextMenu({
    required this.anchor,
    required this.items,
    required this.editable,
    required this.obscured,
    super.key,
  });

  final Offset anchor;
  final List<ContextMenuButtonItem> items;
  final bool editable, obscured;

  static const _shortcuts = {
    ContextMenuButtonType.cut: 'Ctrl+X',
    ContextMenuButtonType.copy: 'Ctrl+C',
    ContextMenuButtonType.paste: 'Ctrl+V',
    ContextMenuButtonType.selectAll: 'Ctrl+A',
  };

  /// The rows in their fixed order; what is never offered here is left out.
  List<ContextMenuButtonType> get rows => [
    if (editable && !obscured) ContextMenuButtonType.cut,
    if (!obscured) ContextMenuButtonType.copy,
    if (editable) ContextMenuButtonType.paste,
    ContextMenuButtonType.selectAll,
  ];

  @override
  Widget build(BuildContext context) {
    final data = InteractionScope.of(context);
    final tokens = Theme.of(context).extension<StarBridgeTokens>();
    final radius = tokens?.shape.radiusSmall ?? 6;
    final offered = {for (final item in items) item.type: item.onPressed};
    return CustomSingleChildLayout(
      delegate: DesktopTextSelectionToolbarLayoutDelegate(anchor: anchor),
      child: ExcludeFocus(
        child: Material(
          key: const Key('starbridge-text-menu'),
          color: data.palette.raised,
          shape: RoundedRectangleBorder(
            borderRadius: suiteRadius(data.suite, radius),
            side: BorderSide(color: data.palette.border),
          ),
          elevation: 8,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final type in rows)
                    _row(context, data, type, offered[type]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    InteractionData data,
    ContextMenuButtonType type,
    VoidCallback? onPressed,
  ) {
    final label = _label(context, type);
    final trailing = Text(
      _shortcuts[type]!,
      style: TextStyle(
        fontSize: 12,
        color: onPressed != null
            ? data.palette.textSecondary
            : data.palette.textDisabled,
      ),
    );
    final key = ValueKey('starbridge-text-menu-${type.name}');
    if (data.suite == InteractionSuite.standard) {
      return MenuItemButton(
        key: key,
        requestFocusOnHover: false,
        onPressed: onPressed,
        trailingIcon: trailing,
        child: Text(label),
      );
    }
    return SuitePressable(
      key: key,
      kind: PressableKind.menuItem,
      semanticLabel: label,
      minHeight: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      onActivate: onPressed == null ? null : (_) => onPressed(),
      child: ExcludeSemantics(
        child: Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 24),
            trailing,
          ],
        ),
      ),
    );
  }

  static String _label(BuildContext context, ContextMenuButtonType type) {
    final locale = Localizations.localeOf(context);
    final hant =
        locale.scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    final (cn, tw, en) = switch (type) {
      ContextMenuButtonType.cut => ('剪切', '剪下', 'Cut'),
      ContextMenuButtonType.copy => ('复制', '複製', 'Copy'),
      ContextMenuButtonType.paste => ('粘贴', '貼上', 'Paste'),
      _ => ('全选', '全選', 'Select all'),
    };
    return locale.languageCode != 'zh'
        ? en
        : hant
        ? tw
        : cn;
  }
}

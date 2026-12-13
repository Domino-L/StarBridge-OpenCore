import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_select_field.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';

import '../../app/localization/app_strings.dart';
import '../../app/menu_overlay/tools/menu_tools.dart';
import 'overlay_settings_help.dart';
import '../../platform/window/menu_toolbar_preferences.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';

/// Shared controls for the app settings and the menu's settings window.
class MenuToolbarEditor extends StatelessWidget {
  const MenuToolbarEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.showTitle = true,
    this.hangarWidgetShown,
    this.onHangarWidget,
  });
  final MenuToolbarPreferences value;
  final bool showTitle;
  final bool enabled;
  final ValueChanged<MenuToolbarPreferences> onChanged;

  /// D378: the widget bar (top left, under the clock). Null where the menu's
  /// widgets are not reachable, such as the app settings page.
  final bool? hangarWidgetShown;
  final ValueChanged<bool>? onHangarWidget;
  @override
  Widget build(BuildContext context) {
    String text(String key) => AppStrings.of(context).text('menu.toolbar.$key');
    Widget choice(
      String key,
      String selected,
      List<String> choices,
      ValueChanged<String> changed,
    ) => StarBridgeSelectField<String>(
      key: ValueKey('menu-toolbar-$key'),
      identity: 'menu-toolbar-$key',
      value: selected,
      decoration: InputDecoration(labelText: text(key)),
      options: [
        for (final option in choices)
          StarBridgeSelectOption(value: option, label: text(option)),
      ],
      onSelected: !enabled
          ? null
          : (v, _) {
              changed(v);
            },
    );
    final knownOrder = value.order.where(menuToolsById.containsKey).toList();
    void reorder(List<String> order) {
      var index = 0;
      onChanged(
        value.copyWith(
          order: [
            for (final id in value.order)
              if (menuToolsById.containsKey(id)) order[index++] else id,
          ],
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTitle)
            Text(text('title'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          OverlaySettingsHelp(text('hint')),
          StarBridgeSwitch.tile(
            key: const ValueKey('menu-toolbar-unread'),
            label: text('showUnreadBadges'),
            value: value.showUnreadBadges,
            onChanged: !enabled
                ? null
                : (v) => onChanged(value.copyWith(showUnreadBadges: v)),
          ),
          const SizedBox(height: 12),
          choice('position', value.position, const [
            'bottom',
            'top',
          ], (v) => onChanged(value.copyWith(position: v))),
          const SizedBox(height: 12),
          choice('density', value.density, const [
            'compact',
            'standard',
            'comfortable',
          ], (v) => onChanged(value.copyWith(density: v))),
          const SizedBox(height: 12),
          choice('labels', value.labels, const [
            'auto',
            'iconsOnly',
          ], (v) => onChanged(value.copyWith(labels: v))),
          const SizedBox(height: 12),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: knownOrder.length,
            onReorderItem: (from, to) {
              if (!enabled) return;
              final order = [...knownOrder];
              final id = order.removeAt(from);
              order.insert(to, id);
              reorder(order);
            },
            itemBuilder: (context, index) {
              final id = knownOrder[index];
              final title = AppStrings.of(context)
                  .text(menuToolsById[id]!.titleKey);
              return ListTile(
                key: ValueKey('menu-toolbar-item-$id'),
                contentPadding: EdgeInsets.zero,
                leading: id == 'hud'
                    ? Semantics(
                        label: text('alwaysVisible'),
                        toggled: true,
                        child: SizedBox(
                          width: 60,
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: StarBridgeIcon(
                              StarBridgeIconSemantic.overlay,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      )
                    : StarBridgeSwitch(
                        label: title,
                        key: ValueKey('menu-toolbar-visible-$id'),
                        value: !value.hidden.contains(id),
                        onChanged: !enabled
                            ? null
                            : (visible) => onChanged(
                                value.copyWith(
                                  hidden: visible
                                      ? value.hidden
                                            .where((item) => item != id)
                                            .toList()
                                      : [...value.hidden, id],
                                ),
                              ),
                      ),
                title: Text(title),
                subtitle: id == 'hud' ? Text(text('alwaysVisible')) : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StarBridgeIconAction(
                      label: text('earlier'),
                      icon: const RotatedBox(
                        quarterTurns: 2,
                        child: StarBridgeIcon(
                          StarBridgeIconSemantic.menuDown,
                          size: 18,
                        ),
                      ),
                      onActivate: !enabled || index == 0
                          ? null
                          : (_) {
                              final order = [...knownOrder];
                              order[index] = order[index - 1];
                              order[index - 1] = id;
                              reorder(order);
                            },
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      enabled: enabled,
                      child: StarBridgeTooltip(
                        message: text('move'),
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: StarBridgeIcon(
                            StarBridgeIconSemantic.dragHandle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          StarBridgeActionButton(
            key: const Key('menu-toolbar-reset'),
            kind: StarBridgeActionKind.quiet,
            onActivate: !enabled
                ? null
                : (_) {
                    final reset = const MenuToolbarPreferences();
                    var index = 0;
                    onChanged(
                      reset.copyWith(
                        position: value.position,
                        order: [
                          for (final id in value.order)
                            if (menuToolsById.containsKey(id))
                              reset.order[index++]
                            else
                              id,
                          ...reset.order.skip(index),
                        ],
                        hidden: value.hidden
                            .where((id) => !menuToolsById.containsKey(id))
                            .toList(),
                      ),
                    );
                  },
            child: Text(text('reset')),
          ),
          if (onHangarWidget != null && hangarWidgetShown != null) ...[
            const SizedBox(height: 16),
            Text(
              text('widgets'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            OverlaySettingsHelp(text('widgetsHint')),
            StarBridgeSwitch.tile(
              key: const ValueKey('menu-toolbar-widget-execHangar'),
              label: AppStrings.of(context).text('execHangar.widgetSettings'),
              value: hangarWidgetShown!,
              onChanged: !enabled ? null : onHangarWidget,
            ),
          ],
        ],
      ),
    );
  }
}

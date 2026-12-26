import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'key_bindings_detail.dart';
import 'key_bindings_index.dart';
import 'key_bindings_port.dart';
import 'key_bindings_split.dart' show KeyBindingsMeasured;

/// Below the keyboard: how to read it and which files were read, then the
/// searchable list that follows the device and situation on screen.
final class KeyBindingsLower extends StatelessWidget {
  const KeyBindingsLower({
    required this.preview,
    required this.selected,
    required this.shortcuts,
    required this.folded,
    required this.toggle,
    required this.index,
    required this.snapshot,
    required this.query,
    required this.scene,
    required this.device,
    required this.onlyChanged,
    required this.blocked,
    required this.search,
    required this.onSearch,
    required this.onOnlyChanged,
    required this.onOpen,

    required this.listHeight,
    required this.helpOpen,
    required this.onHelp,
    this.mouse,
    this.instance,

    this.onToolbarHeight,
    super.key,
  });

  /// The bar's measured height, for the page to share the window by (review
  /// CX-KEYBIND-SPLIT-073-R1 P2).
  final ValueChanged<double>? onToolbarHeight;

  /// Keyboard view lists keys only, mouse view mouse inputs only; null: either.
  final bool? mouse;

  /// Which stick, like the drawing; null for other devices.
  final int? instance;
  final KeyBindingsIndex? index;
  final KeyBindingsSnapshot? snapshot;
  final String query, scene;

  /// The Host's device name: 'keyboardMouse', 'gamepad' or 'joystick'.
  final String device;
  final bool onlyChanged, blocked;
  final TextEditingController search;
  final VoidCallback onSearch;
  final ValueChanged<bool> onOnlyChanged;
  final Widget? preview;
  final KeyBindingAction? selected;
  final Set<String> shortcuts, folded;
  final ValueChanged<String> toggle;
  final void Function(KeyBindingAction, KeyBindingRef?) onOpen;

  /// The list's height; null folds it away and leaves the search line.
  final double? listHeight;
  final bool helpOpen;
  final VoidCallback onHelp;

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final tokens = context.tokens;
    final secondary = TextStyle(color: tokens.colors.textSecondary);
    final help = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('help.title'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        for (final key in const [
          'help.open',
          'help.layer',
          'help.list',
          'help.layout',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(t(key), style: secondary.copyWith(fontSize: 13)),
          ),
        if (snapshot?.path case final path?) ...[
          const SizedBox(height: 6),
          SelectableText(
            [
              t('file').replaceFirst('{path}', path),
              if (snapshot?.modifiedAt case final modified?)
                t('modified').replaceFirst('{time}', _time(modified)),
              if (snapshot?.namesPath case final namesPath?)
                t('namesFile').replaceFirst('{path}', namesPath),
              if (snapshot?.defaultsVersion case final build?)
                t('defaultsBuild').replaceFirst('{0}', build),
            ].join('\n'),
            key: const Key('key-bindings-file'),
            style: secondary.copyWith(fontSize: 12),
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        ],
      ],
    );
    return _list(context, strings, t, secondary, help);
  }

  Widget _list(
    BuildContext context,
    AppStrings strings,
    String Function(String) t,
    TextStyle secondary,
    Widget help,
  ) {
    final tokens = context.tokens;
    final index = this.index;
    final rows = <Widget>[];
    var count = 0;
    Widget? detail;
    for (final map in index?.snapshot.maps ?? const <KeyBindingMap>[]) {
      if (query.isEmpty && !KeyBindingsIndex.inScene(map.name, scene)) {
        continue;
      }
      final names = index!.actionNames[map.name]!;
      final row = <Widget>[];
      for (final action in map.actions) {
        final entries = action.bindings.where((b) {
          if (b.device == 'unknown') return true;
          if (b.device != device) return false;
          if (instance != null && b.instance != instance) return false;
          if (mouse == null || b.cleared) return true;
          return KeyBindingRef(map, action, b, null).isMouse == mouse;
        }).toList();
        final name = names[action.name];
        // A search keeps to this device too; an action bound nowhere still shows, as unbound.
        if (entries.isEmpty && (query.isEmpty || action.bindings.isNotEmpty)) {
          continue;
        }
        if (query.isNotEmpty &&
            !KeyBindingsIndex.matches(
              strings,
              action,
              name,
              query,
              entries: entries,
            )) {
          continue;
        }
        if (onlyChanged && !entries.any((e) => e.customized)) continue;
        final opens = mouse == false
            ? entries.where((e) => !e.cleared && e.device == device).firstOrNull
            : null;
        count++;
        final selection = BindingSelection(
          map,
          action,
          name ?? t('noName'),
          entries,
        );
        final active = selected == action;
        if (active) {
          detail = KeyBindingDetail(
            key: ObjectKey(action),
            selection: selection,
            index: index,
            shortcuts: shortcuts,
          );
        }
        row.add(
          KeyBindingRow(
            selection: selection,
            active: active,
            onTap: () => onOpen(
              action,
              opens == null ? null : KeyBindingRef(map, action, opens, name),
            ),
          ),
        );
      }
      if (row.isEmpty) continue;
      final closed = query.isEmpty && folded.contains(map.name);
      rows.add(
        InkWell(
          key: Key('key-group-${map.name}'),
          onTap: query.isEmpty ? () => toggle(map.name) : null,
          child: Container(
            height: 28,
            color: tokens.surfaces.panel.fill,
            child: Row(
              children: [
                StarBridgeIcon(
                  closed
                      ? StarBridgeIconSemantic.forward
                      : StarBridgeIconSemantic.menuDown,
                  size: 17,
                  color: tokens.colors.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    index.mapNames[map.name] ?? map.name,
                    style: secondary.copyWith(fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text('${row.length}', style: secondary),
                ),
              ],
            ),
          ),
        ),
      );
      if (!closed) rows.addAll(row);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyBindingsMeasured(
          onHeight: onToolbarHeight ?? (_) {},
          child: Row(
            children: [
              StarBridgeActionButton(
                kind: StarBridgeActionKind.quiet,
                controlKey: const Key('key-bindings-help'),
                onActivate: (_) => onHelp(),
                child: Text(t(helpOpen ? 'help.hide' : 'help.show')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StarBridgeFieldFrame(
                  enabled: true,
                  builder: (_, focus) => TextField(
                    key: const Key('key-bindings-search'),
                    focusNode: focus,
                    controller: search,
                    onChanged: (_) => onSearch(),
                    decoration: InputDecoration(labelText: t('search')),
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
                ),
              ),
              if (index?.hasDefaults == true) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 170,
                  child: StarBridgeCheckboxTile(
                    controlKey: const Key('key-bindings-only-changed'),
                    value: onlyChanged,
                    label: t('onlyChanged'),
                    onChanged: onOnlyChanged,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Text(
                t('count').replaceFirst('{0}', '$count'),
                key: const Key('key-bindings-count'),
                style: secondary.copyWith(fontSize: 12.5),
              ),
            ],
          ),
        ),
        if (listHeight case final height?) ...[
          SizedBox(height: tokens.space.xs),
          SizedBox(
            height: height,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final compact = bounds.maxWidth < 760;
                final list = Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 28,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  t('detail.action'),
                                  style: secondary,
                                ),
                              ),
                              Text(t('detail.current'), style: secondary),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: rows.isEmpty && index != null && !blocked
                            ? Center(
                                key: const Key('key-bindings-no-match'),
                                child: Text(
                                  t(
                                    index.hasDefaults
                                        ? 'noMatch'
                                        : 'noMatchChanged',
                                  ),
                                  style: secondary,
                                ),
                              )
                            : ListView.builder(
                                primary: false,
                                padding: EdgeInsets.zero,
                                key: const Key('key-bindings-list'),
                                itemCount: rows.length,
                                itemBuilder: (_, i) => rows[i],
                              ),
                      ),
                    ],
                  ),
                );
                final inspector = DecoratedBox(
                  key: const Key('key-bindings-detail'),
                  decoration: BoxDecoration(
                    border: Border.all(color: tokens.surfaces.panel.border),
                    borderRadius: BorderRadius.circular(6),
                    color: tokens.surfaces.panel.fill,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (preview != null) Center(child: preview),
                        if (helpOpen) ...[help, const Divider()],
                        if (detail != null)
                          detail
                        else
                          Text(t('detail.choose'), style: secondary),
                      ],
                    ),
                  ),
                );
                if (compact) {
                  return Column(
                    children: [
                      Expanded(child: list),
                      if (helpOpen || detail != null)
                        Expanded(child: inspector),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: preview == null
                          ? (bounds.maxWidth * .52).clamp(360.0, 640.0)
                          : bounds.maxWidth * .41,
                      child: list,
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: inspector),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

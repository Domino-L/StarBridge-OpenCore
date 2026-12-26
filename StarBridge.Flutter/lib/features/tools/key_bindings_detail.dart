import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'key_bindings_index.dart';
import 'key_bindings_labels.dart';
import 'key_bindings_port.dart';

final class BindingSelection {
  const BindingSelection(this.map, this.action, this.name, this.entries);
  final KeyBindingMap map;
  final KeyBindingAction action;
  final String name;
  final List<KeyBindingEntry> entries;
  bool get changed => entries.any((e) => e.customized);
  bool get unbound => entries.every((e) => e.cleared);

  String current(AppStrings strings) => entries.isEmpty
      ? strings.text('keyBindings.unbound')
      : entries
            .map((e) => keyBindingLabel(strings, e, includeMode: false))
            .join(' / ');
}

class _KeyBox extends StatelessWidget {
  const _KeyBox(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: context.tokens.surfaces.panel.border),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
    ),
  );
}

class KeyBindingRow extends StatelessWidget {
  const KeyBindingRow({
    super.key,
    required this.selection,
    required this.active,
    required this.onTap,
  });
  final BindingSelection selection;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final status = selection.unbound
        ? colors.textDisabled
        : selection.changed
        ? colors.warning
        : colors.stateAccent;
    return Semantics(
      selected: active,
      child: InkWell(
        key: Key('key-binding-${selection.action.name}'),
        onTap: onTap,
        child: Ink(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: active ? colors.stateAccentSoft : null,
            border: Border(
              bottom: BorderSide(color: context.tokens.surfaces.panel.border),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      selection.name,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: active ? colors.stateAccent : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: status,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _KeyBox(selection.current(AppStrings.of(context))),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class KeyBindingDetail extends StatelessWidget {
  const KeyBindingDetail({
    super.key,
    required this.selection,
    required this.index,
    required this.shortcuts,
  });
  final BindingSelection selection;
  final KeyBindingsIndex index;
  final Set<String> shortcuts;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final tokens = context.tokens;
    final colors = tokens.colors;
    final secondary = TextStyle(fontSize: 12, color: colors.textSecondary);
    final group = selection.map.name;
    final notes = <String>{};
    for (final e in selection.entries.where((e) => !e.cleared)) {
      if (matchingShortcut(e, shortcuts) != null) {
        notes.add(
          t('sharedShortcut').replaceFirst(
            '{0}',
            keyBindingLabel(strings, e, includeMode: false),
          ),
        );
      }
      final ref = KeyBindingRef(
        selection.map,
        selection.action,
        e,
        selection.name,
      );
      for (final other in index.refs) {
        if (other.action == selection.action ||
            other.entry.device != e.device ||
            other.entry.instance != e.instance ||
            other.key != ref.key ||
            other.modifiers != ref.modifiers) {
          continue;
        }
        notes.add(
          t('detail.shared')
              .replaceFirst('{0}', t('scene.${other.scene}'))
              .replaceFirst('{1}', other.name ?? t('noName'))
              .replaceFirst(
                '{2}',
                keyBindingLabel(strings, e, includeMode: false),
              ),
        );
      }
    }
    final status = selection.unbound
        ? t('unbound')
        : selection.changed
        ? t('tag.changed')
        : t('detail.normal');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "${t('scene.${keyBindingScene(group)}')}  ›  ${index.mapNames[group]}",
          style: secondary,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                selection.name,
                key: const Key('key-bindings-detail-name'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: colors.stateAccentSoft,
              ),
              child: Text(
                status,
                style: TextStyle(
                  color: selection.changed
                      ? colors.warning
                      : colors.stateAccent,
                ),
              ),
            ),
            const SizedBox(width: 14),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              controlKey: const Key('key-bindings-rebind'),
              onActivate: (source) => showStarBridgeDialog<void>(
                context,
                source: source,
                builder: (_) => StarBridgeAlertDialog(
                  title: t('detail.edit'),
                  message: t('detail.guide')
                      .replaceFirst('{0}', selection.name),
                  actions: [
                    StarBridgeDialogAction.close(
                      label: t('panel.close'),
                      kind: StarBridgeActionKind.secondary,
                    ),
                  ],
                ),
              ),
              child: Text(t('detail.edit')),
            ),
          ],
        ),
        Divider(height: 22, color: tokens.surfaces.panel.border),
        for (final entry in <KeyBindingEntry?>[
          ...selection.entries,
          if (selection.entries.isEmpty) null,
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(t('detail.default'), style: secondary),
                _KeyBox(index.defaultLabel(strings, selection.action, entry)),
                const Text('→'),
                Text(t('detail.current'), style: secondary),
                _KeyBox(
                  entry == null
                      ? t('unbound')
                      : keyBindingLabel(strings, entry, includeMode: false),
                ),
                if (entry != null && !entry.cleared) ...[
                  Text(t('detail.trigger'), style: secondary),
                  Text(
                    keyBindingMode(strings, entry) ??
                        (entry.mode == null || entry.mode == 'press'
                            ? t('detail.press')
                            : t('detail.unknown')),
                  ),
                ],
              ],
            ),
          ),
        for (final note in notes)
          Text(note, style: TextStyle(color: colors.warning)),
      ],
    );
  }
}

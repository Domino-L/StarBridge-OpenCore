import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_compact_select.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'key_bindings_names.dart';
import 'key_bindings_port.dart';

Widget buildKeyBindingsNamesLanguage(
  BuildContext context, {
  required KeyBindingsSnapshot snapshot,
  required TextStyle style,
  required String? localization,
  required String Function(String) t,
  required ValueChanged<String> onSelected,
}) {
  final follow = t('localization.follow');
  final options = [
    StarBridgeSelectOption<String>(value: '', label: follow),
    for (final folder in snapshot.localizations)
      StarBridgeSelectOption<String>(
        value: folder,
        label: keyBindingLocalizationName(folder),
      ),
  ];
  return Wrap(
    spacing: 10,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(t('localization.label'), style: style),
      SizedBox(
        width: 220,
        child: StarBridgeCompactSelect<String>(
          identity: 'key-bindings-localization',
          controlKey: const Key('key-bindings-localization'),
          semanticLabel: t('localization.label'),
          isDense: true,
          options: options,
          value: snapshot.localizationFallback ? '' : localization ?? '',
          onSelected: (value, _) => onSelected(value),
        ),
      ),
      if (snapshot.localizationFallback && localization != null)
        Text(
          t('localization.missing')
              .replaceFirst('{0}', keyBindingLocalizationName(localization)),
          key: const Key('key-bindings-localization-missing'),
          style: style.copyWith(color: context.tokens.colors.warning),
        ),
    ],
  );
}

Widget keyBindingsServer(
  String label,
  String value,
  ValueChanged<String> select,
) => SizedBox(
  width: 118,
  child: StarBridgeCompactSelect<String>(
    identity: 'key-bindings-server-menu',
    controlKey: const Key('key-bindings-channel'),
    semanticLabel: label,
    isDense: true,
    options: [
      for (final id in const ['LIVE', 'PTU'])
        StarBridgeSelectOption<String>(value: id, label: id),
    ],
    value: value,
    onSelected: (id, _) => select(id),
  ),
);

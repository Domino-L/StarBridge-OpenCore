import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'key_bindings_layouts.dart';
import 'key_bindings_split.dart';

Widget keyBindingsStageControls(
  BuildContext context, {
  required TextStyle secondary,
  required Map<String, int> counts,
  required String device,
  required String layer,
  required int stick,
  required KeyBindingsKeyboardSize size,
  required bool manySideButtons,
  required bool saveFailed,
  required ValueChanged<String> onLayerChanged,
  required ValueChanged<int> onStickChanged,
  required ValueChanged<KeyBindingsKeyboardSize> onSizeChanged,
  required ValueChanged<bool> onMouseStyleChanged,
}) {
  final strings = AppStrings.of(context);
  String t(String key) => strings.text('keyBindings.$key');
  final label = secondary.copyWith(fontSize: 12.5);
  // The label moves above its choices where both do not fit on one line.
  Widget labelled(String text, Widget child) => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(text, style: label),
      child,
    ],
  );
  String layerName(String layer, int count) {
    final name = keyCapLegend(strings, layer);
    return count > 0 ? '$name $count' : name;
  }

  final left = switch (device) {
    'keyboard' => labelled(
      t('hold'),
      keyBindingsChoices(
        'layer',
        [
          ('', t('holdNone'), true),
          for (final layer in const ['lalt', 'ralt', 'lctrl', 'lshift'])
            (
              layer,
              layerName(layer, counts[layer] ?? 0),
              (counts[layer] ?? 0) > 0,
            ),
        ],
        layer,
        onLayerChanged,
      ),
    ),
    'mouse' => labelled(
      t('hold'),
      keyBindingsChoices(
        'mouse-layer',
        [
          ('', t('holdNone'), true),
          ('lalt', layerName('lalt', 0), true),
          ('ralt', layerName('ralt', 0), true),
        ],
        layer,
        onLayerChanged,
      ),
    ),
    'gamepad' => labelled(
      t('hold'),
      keyBindingsChoices(
        'gamepad-layer',
        [('', t('holdNone'), true), ('shoulderl', t('device.bumperL'), true)],
        layer,
        onLayerChanged,
      ),
    ),
    _ => keyBindingsChoices(
      'stick',
      [
        for (final n in const [1, 2])
          ('$n', t('device.stickNumber').replaceFirst('{0}', '$n'), true),
      ],
      '$stick',
      (value) => onStickChanged(int.parse(value)),
    ),
  };
  final right = switch (device) {
    'keyboard' => labelled(
      t('keyboardSize'),
      keyBindingsChoices(
        'size',
        [
          for (final option in KeyBindingsKeyboardSize.values)
            (option.name, t('size.${option.name}'), true),
        ],
        size.name,
        (value) => onSizeChanged(KeyBindingsKeyboardSize.values.byName(value)),
      ),
    ),
    'mouse' => labelled(
      t('mouseStyle'),
      keyBindingsChoices(
        'mouse-style',
        [
          ('standard', t('mouse.standard'), true),
          ('many', t('mouse.many'), true),
        ],
        manySideButtons ? 'many' : 'standard',
        (value) => onMouseStyleChanged(value == 'many'),
      ),
    ),
    'gamepad' => Text(t('device.gamepadNote'), style: label),
    _ => Text(t('device.stickNote'), style: label),
  };
  return Wrap(
    alignment: WrapAlignment.spaceBetween,
    runSpacing: 8,
    spacing: 16,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      left,
      right,
      if (saveFailed)
        Text(
          t('saveFailed'),
          key: const Key('key-bindings-save-failed'),
          style: label.copyWith(color: context.tokens.colors.warning),
        ),
    ],
  );
}

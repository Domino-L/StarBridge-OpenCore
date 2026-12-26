import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/settings/help_support_disclosure.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';

Widget keyBindingsHelp() => Builder(
  builder: (context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: HelpSupportDisclosureCard(
      titleKey: 'help.legal.safety.title',
      bodyKey: 'help.legal.safety.body',
      initiallyExpanded: true,
      accent: context.tokens.colors.warning,
    ),
  ),
);

/// Synthetic keys, with a cross-scene overlap and a separate modifier layer.
final class SampleKeyBindings implements KeyBindingsPort {
  @override
  Future<void> saveView(KeyBindingsView view) async {}
  @override
  Future<KeyBindingsSnapshot> read(
    String channel,
    String language, {
    String? localization,
  }) async {
    KeyBindingAction bind(
      String id,
      String key, {
      String? name,
      String? defaultKey,
      String? mode,
    }) => KeyBindingAction(
      id,
      [
        KeyBindingEntry(
          device: 'keyboardMouse',
          instance: 1,
          input: key,
          customized: defaultKey != null,
          mode: mode,
        ),
      ],
      localizedName: name,
      defaultBindings: defaultKey == null
          ? null
          : [
              KeyBindingEntry(
                device: 'keyboardMouse',
                instance: 1,
                input: defaultKey,
                customized: false,
              ),
            ],
    );
    return KeyBindingsSnapshot(
      state: 'ok',
      channel: channel,
      defaultsVersion: '4.10.2',
      maps: [
        KeyBindingMap('spaceship_movement', [
          bind('v_toggle_landing_system', 'g', defaultKey: 'n', mode: 'tap'),
          bind('v_toggle_all_doors', 'k'),
          bind('v_flightready', 'r'),
          bind('v_space_brake', 'space', mode: 'hold'),
          bind('v_vtol_toggle', 'v'),
          bind('v_autoland', 'n', mode: 'delayed_press'),
          bind('v_afterburner', 'lshift'),
          bind('v_strafe_up', 'e'),
          bind('v_strafe_down', 'q'),
          bind('v_strafe_forward', 'w'),
          bind('v_strafe_back', 's'),
          bind('v_strafe_left', 'a'),
          bind('v_strafe_right', 'd'),
          bind('v_ifcs_vector_decoupling_toggle', 'c'),
          bind('v_roll_left', 'z'),
          bind('v_roll_right', 'x'),
          bind('v_atc_request', 'lalt+n'),
        ], localizedName: '驾驶'),
        KeyBindingMap('spaceship_general', [
          bind('v_starmap', 'f2'),
          bind('mobiglas', 'f1'),
          bind('v_lights', 'l'),
          bind('v_view_freelook_mode', 'f4'),
          bind('v_power_toggle', 'u'),
          bind('v_toggle_scan_mode', 'tab'),
          bind('v_invoke_ping', 'b'),
          bind('v_toggle_mining_mode', 'm'),
          bind('v_master_mode_cycle_long', 'j'),
          bind('nextBeacon', 't', name: '下一个信标'),
          bind('previousBeacon', 'y', name: '上一个信标'),
        ]),
        KeyBindingMap('player', [
          bind('dropItem', 'g', name: '放下物品'),
          bind('useItem', 'lalt+g', name: '使用物品'),
        ]),
      ],
    );
  }
}

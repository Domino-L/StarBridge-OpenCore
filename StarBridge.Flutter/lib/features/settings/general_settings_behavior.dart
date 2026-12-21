import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/app_preferences.dart';
import '../../app/routing/exit_application_intent.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'v2/settings_layout.dart';

class GeneralSettingsBehavior extends StatelessWidget {
  const GeneralSettingsBehavior({
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.trayLeftClick = TrayLeftClick.mainWindow,
    this.onTrayLeftClickChanged,
    super.key,
  });

  final ApplicationBehaviorPreferences value;
  final bool enabled;
  final Future<bool> Function(ApplicationBehaviorPreferences value) onChanged;
  final TrayLeftClick trayLeftClick;
  final ValueChanged<TrayLeftClick>? onTrayLeftClickChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final normalized = value.normalize();

    return SettingsGroup(
      title: strings.text('settings.general.behavior.title'),
      rows: [
        _BehaviorRow(
          id: 'general-launch-at-startup',
          title: strings.text('settings.general.behavior.launch.title'),
          description: strings.text(
            'settings.general.behavior.launch.description',
          ),
          control: StarBridgeSwitch(
            controlKey: const Key('general-launch-at-startup'),
            label: strings.text('settings.general.behavior.launch.title'),
            value: normalized.launchAtStartup,
            onChanged: enabled
                ? (selected) => onChanged(
                    normalized
                        .copyWith(
                          launchAtStartup: selected,
                          startMinimized: normalized.startupChoiceMade
                              ? normalized.startMinimized
                              : selected,
                          startupChoiceMade: true,
                        )
                        .normalize(),
                  )
                : null,
          ),
        ),
        _BehaviorRow(
          id: 'general-close-behavior',
          title: strings.text('settings.general.behavior.close.title'),
          description: strings.text(
            'settings.general.behavior.close.description',
          ),
          control: StarBridgeSegmentedControl<bool>(
            controlKey: const Key('general-close-behavior'),
            segments: [
              StarBridgeSegment(
                value: true,
                label: strings.text('settings.general.behavior.close.tray'),
              ),
              StarBridgeSegment(
                value: false,
                label: strings.text('settings.general.behavior.close.exit'),
              ),
            ],
            value: normalized.keepRunningInBackground,
            onChanged: enabled
                ? (selection) => onChanged(
                    normalized.copyWith(
                      keepRunningInBackground: selection,
                      closeBehaviorChoiceMade: true,
                    ),
                  )
                : null,
          ),
        ),
        _BehaviorRow(
          id: 'general-startup-behavior',
          enabled: enabled && normalized.launchAtStartup,
          title: strings.text('settings.general.behavior.startup.title'),
          description: strings.text(
            'settings.general.behavior.startup.description',
          ),
          control: StarBridgeSegmentedControl<bool>(
            controlKey: const Key('general-startup-behavior'),
            segments: [
              StarBridgeSegment(
                value: false,
                label: strings.text('settings.general.behavior.startup.window'),
              ),
              StarBridgeSegment(
                value: true,
                label: strings.text(
                  'settings.general.behavior.startup.background',
                ),
              ),
            ],
            value: normalized.startMinimized,
            onChanged: enabled && normalized.launchAtStartup
                ? (selection) => onChanged(
                    normalized.copyWith(
                      startMinimized: selection,
                      startupChoiceMade: true,
                    ),
                  )
                : null,
          ),
        ),
        _BehaviorRow(
          id: 'general-tray-left-click',
          title: strings.text('settings.general.behavior.trayLeftClick.title'),
          control: StarBridgeSegmentedControl<TrayLeftClick>(
            controlKey: const Key('general-tray-left-click'),
            segments: [
              StarBridgeSegment(
                value: TrayLeftClick.mainWindow,
                label: strings.text(
                  'settings.general.behavior.trayLeftClick.mainWindow',
                ),
              ),
              StarBridgeSegment(
                value: TrayLeftClick.quickCard,
                label: strings.text(
                  'settings.general.behavior.trayLeftClick.quickCard',
                ),
              ),
            ],
            value: trayLeftClick,
            onChanged: enabled ? onTrayLeftClickChanged : null,
          ),
        ),
        _BehaviorRow(
          id: 'general-exit-application',
          title: strings.text('settings.general.behavior.exitNow'),
          control: StarBridgeActionButton(
            controlKey: const Key('general-exit-application'),
            onActivate:
                Actions.maybeFind<ExitApplicationIntent>(context) == null
                ? null
                : (source) => Actions.invoke(
                    context,
                    ExitApplicationIntent(source: source),
                  ),
            child: Text(strings.text('settings.general.behavior.close.exit')),
          ),
        ),
      ],
    );
  }
}

class _BehaviorRow extends StatelessWidget {
  const _BehaviorRow({
    required this.id,
    required this.title,
    this.description,
    required this.control,
    this.enabled = true,
  });

  final String id;
  final String title;
  final String? description;
  final Widget control;
  final bool enabled;

  @override
  Widget build(BuildContext context) => SettingsRow(
    id: id,
    title: title,
    hint: description,
    enabled: enabled,
    trailing: control,
  );
}

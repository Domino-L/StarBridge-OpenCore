import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'v2/settings_layout.dart';
import 'notification_settings_models.dart';
import 'notification_save_queue.dart';

class ContinuousPlayReminderPanel extends StatelessWidget {
  const ContinuousPlayReminderPanel({
    required this.settings,
    required this.enabled,
    required this.onSave,
    super.key,
  });

  final NotificationSettingsValue settings;
  final bool enabled;
  final Future<bool> Function(NotificationSettingsValue settings) onSave;

  @override
  Widget build(BuildContext context) {
    final reminder = settings.continuousPlay;

    final strings = AppStrings.of(context);
    String t(String key) => strings.text('settings.notification.play.$key');
    return SettingsGroup(
      key: const Key('notification-continuous-play-panel'),
      title: t('title'),
      footnote: t('description'),
      rows: [
        SettingsRow(
          title: t('enabled.title'),
          hint: t('enabled.description'),
          enabled: enabled,
          trailing: StarBridgeSwitch(
            controlKey: const Key('notification-play-enabled'),
            label: t('enabled.title'),
            value: reminder.enabled,
            onChanged: !enabled
                ? null
                : (v) => onSave(
                    settings.copyWith(
                      continuousPlay: reminder.copyWith(enabled: v),
                    ),
                  ),
          ),
        ),
        _ReminderIntervals(
          value: reminder,
          enabled: enabled && reminder.enabled,
          onFirstChanged: (minutes) => onSave(
            settings.copyWith(
              continuousPlay: reminder.copyWith(firstReminderMinutes: minutes),
            ),
          ),
          onRepeatChanged: (minutes) => onSave(
            settings.copyWith(
              continuousPlay: reminder.copyWith(repeatReminderMinutes: minutes),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReminderIntervals extends StatelessWidget {
  const _ReminderIntervals({
    required this.value,
    required this.enabled,
    required this.onFirstChanged,
    required this.onRepeatChanged,
  });

  final ContinuousPlayReminderSettings value;
  final bool enabled;
  final Future<bool> Function(int minutes) onFirstChanged;
  final Future<bool> Function(int minutes) onRepeatChanged;

  @override
  Widget build(BuildContext context) {
    final selectors = <Widget>[
      _IntervalSelector(
        key: const Key('notification-play-first'),
        titleKey: 'settings.notification.play.first.title',
        descriptionKey: 'settings.notification.play.first.description',
        value: value.firstReminderMinutes,
        options: ContinuousPlayReminderSettings.supportedFirstReminderMinutes,
        enabled: enabled,
        onChanged: onFirstChanged,
      ),
      _IntervalSelector(
        key: const Key('notification-play-repeat'),
        titleKey: 'settings.notification.play.repeat.title',
        descriptionKey: 'settings.notification.play.repeat.description',
        value: value.repeatReminderMinutes,
        options: ContinuousPlayReminderSettings.supportedRepeatReminderMinutes,
        enabled: enabled,
        onChanged: onRepeatChanged,
      ),
    ];
    return Column(children: selectors);
  }
}

class _IntervalSelector extends StatelessWidget {
  const _IntervalSelector({
    required this.titleKey,
    required this.descriptionKey,
    required this.value,
    required this.options,
    required this.enabled,
    required this.onChanged,
    super.key,
  });

  final String titleKey;
  final String descriptionKey;
  final int value;
  final List<int> options;
  final bool enabled;
  final Future<bool> Function(int minutes) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);

    return SettingsRow(
      title: strings.text(titleKey),
      hint: strings.text(descriptionKey),
      enabled: enabled,
      trailing: SizedBox(
        width: 154,
        child: StarBridgeSelectFormField<int>(
          key: ValueKey((
            value,
            NotificationSaveScope.of(context)?.reverts('play'),
          )),
          identity: ('notification-play-interval', titleKey),
          controlKey: ValueKey('$titleKey-control'),
          semanticLabel: strings.text(titleKey),
          initialValue: value,
          isExpanded: true,
          items: [
            for (final minutes in options)
              DropdownMenuItem(
                value: minutes,
                child: Text(_formatMinutes(strings, minutes)),
              ),
          ],
          onChanged: enabled
              ? (next) {
                  if (next != null && next != value) {
                    onChanged(next);
                  }
                }
              : null,
        ),
      ),
    );
  }
}

String _formatMinutes(AppStrings strings, int minutes) {
  if (minutes % 60 == 0) {
    return strings
        .text('settings.notification.play.hours')
        .replaceAll('{count}', (minutes ~/ 60).toString());
  }
  return strings
      .text('settings.notification.play.minutes')
      .replaceAll('{count}', minutes.toString());
}

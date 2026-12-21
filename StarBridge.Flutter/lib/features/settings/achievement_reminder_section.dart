import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'notification_save_queue.dart';
import 'notification_settings_models.dart';
import 'v2/settings_layout.dart';

/// 成就提醒：庆祝卡片、解锁提示音和弹出位置。只管成就卡；
/// 卡片关掉时另外两项置灰，存的值保留。
class AchievementReminderSection extends StatelessWidget {
  const AchievementReminderSection({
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
    final channels = settings.channels;
    final strings = AppStrings.of(context);
    String t(String key) =>
        strings.text('settings.notification.achievement.$key');
    final queue = NotificationSaveScope.of(context);
    bool live(String id) => enabled && queue?.pending(id) != true;
    Future<bool> edit(String id, NotificationChannelSettings next) =>
        saveNotificationField(
          context,
          id,
          settings,
          onSave,
          (s) => s.copyWith(channels: next),
        );
    Widget toggle(
      String id,
      String title,
      bool value,
      NotificationChannelSettings Function(bool) apply, {
      bool applicable = true,
    }) {
      final active = applicable && live(id);
      return SettingsRow(
        id: id,
        title: t(title),
        hint: t('${title}Hint'),
        enabled: active,
        trailing: StarBridgeSwitch(
          label: t(title),
          controlKey: Key(id),
          value: value,
          onChanged: active ? (v) => edit(id, apply(v)) : null,
        ),
      );
    }

    const position = 'achievement-position';
    final positionActive = channels.achievementCard && live(position);
    return SettingsGroup(
      key: const Key('achievement-reminder-settings'),
      title: t('title'),
      footnote: t('note'),
      rows: [
        toggle(
          'achievement-card',
          'card',
          channels.achievementCard,
          (v) => channels.copyWith(achievementCard: v),
        ),
        toggle(
          'achievement-sound',
          'sound',
          channels.achievementSound,
          (v) => channels.copyWith(achievementSound: v),
          applicable: channels.achievementCard,
        ),
        SettingsRow(
          id: position,
          title: t('position'),
          enabled: positionActive,
          trailing: SizedBox(
            width: 165,
            child: StarBridgeSelectFormField<DesktopNotificationPosition>(
              identity: position,
              controlKey: const Key(position),
              key: ValueKey((
                channels.achievementPosition,
                queue?.reverts(position),
              )),
              initialValue: channels.achievementPosition,
              isExpanded: true,
              semanticLabel: t('position'),
              items: [
                for (final value in DesktopNotificationPosition.values)
                  DropdownMenuItem(
                    value: value,
                    child: Text(
                      strings.text(
                        'settings.notification.position.${value.name}',
                      ),
                    ),
                  ),
              ],
              onChanged: !positionActive
                  ? null
                  : (value) {
                      if (value != null &&
                          value != channels.achievementPosition) {
                        edit(
                          position,
                          channels.copyWith(achievementPosition: value),
                        );
                      }
                    },
            ),
          ),
        ),
      ],
    );
  }
}

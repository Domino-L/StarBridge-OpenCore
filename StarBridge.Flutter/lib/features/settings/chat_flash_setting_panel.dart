import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/chat_flash_preference.dart';
import 'notification_save_queue.dart';
import 'v2/settings_layout.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Settings › Notifications: "来私信时任务栏闪烁" (ChatFlash074, user 11-21):
class ChatFlashSettingPanel extends StatefulWidget {
  const ChatFlashSettingPanel({required this.preference, super.key});

  final ChatFlashPreference preference;

  @override
  State<ChatFlashSettingPanel> createState() => _ChatFlashSettingPanelState();
}

class _ChatFlashSettingPanelState extends State<ChatFlashSettingPanel> {
  ChatFlashMode? _failed;
  Future<void> _save(ChatFlashMode mode) async {
    final owner = widget.preference;
    final queue = NotificationSaveScope.of(context);
    final previous = owner.value;
    Future<bool> submit() async {
      final ok = await owner.set(mode);
      if (!ok && queue != null && owner.value == mode) owner.value = previous;
      return ok;
    }

    final ok = await (queue?.submit(owner, mode, submit) ?? submit());
    if (mounted && identical(owner, widget.preference)) {
      setState(() => _failed = ok ? null : mode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.preference;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('chatFlash.$key');

    final queue = NotificationSaveScope.of(context);
    final pending = queue?.intent<ChatFlashMode>(owner);
    return SettingsGroup(
      key: const Key('notification-chat-flash-panel'),
      rows: [
        SettingsRow(
          title: t('title'),
          hint: t('description'),
          enabled: pending == null,
          below: ValueListenableBuilder<ChatFlashMode>(
            valueListenable: owner,
            // Narrow panels and long labels (English) scroll sideways instead of
            // overflowing, as the interaction-style choice does.
            builder: (context, value, _) => LayoutBuilder(
              builder: (context, constraints) {
                const minimum = 420.0;
                final choices = SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: constraints.maxWidth > minimum
                        ? constraints.maxWidth
                        : minimum,
                    child: StarBridgeSegmentedControl<ChatFlashMode>(
                      controlKey: const Key('notification-chat-flash'),
                      segments: [
                        for (final mode in ChatFlashMode.values)
                          StarBridgeSegment(value: mode, label: t(mode.name)),
                      ],
                      value: pending ?? value,
                      onChanged: pending == null ? _save : null,
                    ),
                  ),
                );
                if (_failed == null || pending != null) return choices;
                final tokens = context.tokens;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    choices,
                    SizedBox(height: tokens.space.sm),
                    Row(
                      key: const Key('notification-chat-flash-save-failed'),
                      children: [
                        Expanded(
                          child: Text(
                            queue == null
                                ? t('saveFailed')
                                : strings.text(
                                    'settings.notification.v2.flashFailed',
                                  ),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.colors.danger),
                          ),
                        ),
                        SizedBox(width: tokens.space.sm),
                        StarBridgeActionButton(
                          controlKey: const Key(
                            'notification-chat-flash-retry',
                          ),
                          onActivate: (_) => _save(_failed!),
                          child: Text(t('retry')),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

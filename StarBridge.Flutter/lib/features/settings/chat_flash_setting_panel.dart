import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/chat_flash_preference.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'notification_settings_common.dart';

/// Settings › Notifications: "来私信时任务栏闪烁" (ChatFlash074, user 11-21):
/// always (default) / only when minimized / never. A device preference: it
/// applies at once and is not part of the page's save bar. A write that
/// fails says so (the choice still applies this run) and offers a retry.
class ChatFlashSettingPanel extends StatefulWidget {
  const ChatFlashSettingPanel({required this.preference, super.key});

  final ChatFlashPreference preference;

  @override
  State<ChatFlashSettingPanel> createState() => _ChatFlashSettingPanelState();
}

class _ChatFlashSettingPanelState extends State<ChatFlashSettingPanel> {
  bool _saveFailed = false;
  int _request = 0;

  void _save(ChatFlashMode mode) {
    final request = ++_request;
    unawaited(
      widget.preference.set(mode).then((saved) {
        // Only the newest request decides (A→B→A, or retrying the same mode,
        // would fool a value check); an older reply is stale.
        if (mounted && request == _request) {
          setState(() => _saveFailed = !saved);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.preference;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('chatFlash.$key');
    return NotificationSettingsPanel(
      key: const Key('notification-chat-flash-panel'),
      icon: StarBridgeIconSemantic.reminder,
      titleKey: 'chatFlash.title',
      descriptionKey: 'chatFlash.description',
      accentColor: context.tokens.colors.info,
      child: ValueListenableBuilder<ChatFlashMode>(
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
                  value: value,
                  onChanged: _save,
                ),
              ),
            );
            if (!_saveFailed) return choices;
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
                        t('saveFailed'),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: tokens.colors.danger),
                      ),
                    ),
                    SizedBox(width: tokens.space.sm),
                    StarBridgeActionButton(
                      controlKey: const Key('notification-chat-flash-retry'),
                      onActivate: (_) => _save(owner.value),
                      child: Text(t('retry')),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

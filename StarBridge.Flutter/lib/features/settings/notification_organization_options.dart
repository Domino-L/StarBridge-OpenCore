import 'package:flutter/foundation.dart';

enum NotificationChatMode { inherit, enabled, disabled }

@immutable
class NotificationOrganizationOptions {
  const NotificationOrganizationOptions({
    this.chat = NotificationChatMode.enabled,
    this.announcement = NotificationChatMode.inherit,
    this.tasks = true,
    this.activity = NotificationChatMode.disabled,
    this.quietEnabled = false,
    this.startMinute = 1320,
    this.endMinute = 480,
  });
  final NotificationChatMode chat;
  final NotificationChatMode announcement, activity;
  final bool tasks;
  final bool quietEnabled;
  final int startMinute, endMinute;

  NotificationOrganizationOptions copyWith({
    NotificationChatMode? chat,
    NotificationChatMode? announcement,
    bool? tasks,
    bool? quietEnabled,
    int? startMinute,
    int? endMinute,
  }) => NotificationOrganizationOptions(
    chat: chat ?? this.chat,
    announcement: announcement ?? this.announcement,
    tasks: tasks ?? this.tasks,
    activity: activity,
    quietEnabled: quietEnabled ?? this.quietEnabled,
    startMinute: startMinute ?? this.startMinute,
    endMinute: endMinute ?? this.endMinute,
  );

  bool get valid =>
      startMinute >= 0 &&
      startMinute < 1440 &&
      endMinute >= 0 &&
      endMinute < 1440 &&
      startMinute != endMinute;

  Map<String, Object?> toWire() => {
    'tasks': tasks,
    'typeRules': [
      {'type': 'chat', 'mode': chat.name},
      {'type': 'announcement', 'mode': announcement.name},
      {'type': 'activity', 'mode': activity.name},
    ],
    'quietHours': {
      'enabled': quietEnabled,
      'startMinute': startMinute,
      'endMinute': endMinute,
      'clock': 'local',
    },
  };

  static NotificationOrganizationOptions parse(Map row) {
    final types = row['typeRules'], q = row['quietHours'];
    if (types is! List ||
        types.length > 3 ||
        (row.containsKey('tasks') && row['tasks'] is! bool) ||
        q is! Map ||
        q['enabled'] is! bool ||
        q['startMinute'] is! int ||
        q['endMinute'] is! int ||
        q['clock'] != 'local') {
      throw const FormatException('Invalid organization notification options');
    }
    final seen = <String>{};
    const defaults = NotificationOrganizationOptions();
    var chat = defaults.chat;
    var announcement = defaults.announcement;
    var activity = defaults.activity;
    for (final t in types) {
      if (t is! Map ||
          !['chat', 'announcement', 'activity'].contains(t['type']) ||
          !seen.add(t['type'] as String) ||
          !NotificationChatMode.values.any((m) => m.name == t['mode'])) {
        throw const FormatException('Invalid notification type rule');
      }
      if (t['type'] == 'chat') {
        chat = NotificationChatMode.values.byName(t['mode'] as String);
      }
      if (t['type'] == 'announcement') {
        announcement = NotificationChatMode.values.byName(t['mode'] as String);
      }
      if (t['type'] == 'activity') {
        activity = NotificationChatMode.values.byName(t['mode'] as String);
      }
    }
    final result = NotificationOrganizationOptions(
      chat: chat,
      announcement: announcement,
      tasks: row['tasks'] as bool? ?? defaults.tasks,
      activity: activity,
      quietEnabled: q['enabled'] as bool,
      startMinute: q['startMinute'] as int,
      endMinute: q['endMinute'] as int,
    );
    if (!result.valid) throw const FormatException('Invalid quiet hours');
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is NotificationOrganizationOptions &&
      chat == other.chat &&
      announcement == other.announcement &&
      tasks == other.tasks &&
      activity == other.activity &&
      quietEnabled == other.quietEnabled &&
      startMinute == other.startMinute &&
      endMinute == other.endMinute;
  @override
  int get hashCode => Object.hash(
    chat,
    announcement,
    tasks,
    activity,
    quietEnabled,
    startMinute,
    endMinute,
  );
}

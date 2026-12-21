import 'notification_organization_options.dart';
import 'notification_settings_models.dart';

enum OrganizationPreset { all, off, custom }

enum OrganizationItem { chat, announcement, tasks }

/// 一个组织当前的模式和细项。
typedef OrganizationChoice = ({
  NotificationSourceMode mode,
  NotificationOrganizationOptions options,
});

/// 主舰队没有待办。定时免打扰独立于预设和开关。
({bool chat, bool announcement, bool tasks}) organizationSwitches(
  OrganizationChoice choice, {
  required bool fleet,
}) {
  final normal = choice.mode == NotificationSourceMode.normal;
  final options = choice.options;
  return (
    chat: normal && options.chat != NotificationChatMode.disabled,
    announcement:
        normal && options.announcement != NotificationChatMode.disabled,
    tasks:
        !fleet &&
        choice.mode != NotificationSourceMode.doNotDisturb &&
        options.tasks,
  );
}

OrganizationPreset organizationPreset(
  OrganizationChoice choice, {
  required bool fleet,
}) {
  final shown = organizationSwitches(choice, fleet: fleet);
  if (!shown.chat && !shown.announcement && !shown.tasks) {
    return OrganizationPreset.off;
  }
  if (shown.chat && shown.announcement && (fleet || shown.tasks)) {
    return OrganizationPreset.all;
  }
  return OrganizationPreset.custom;
}

OrganizationChoice applyOrganizationPreset(
  OrganizationChoice choice,
  OrganizationPreset preset, {
  required bool fleet,
}) => switch (preset) {
  OrganizationPreset.all => (
    mode: NotificationSourceMode.normal,
    options: choice.options.copyWith(
      chat: NotificationChatMode.enabled,
      announcement: NotificationChatMode.enabled,
      tasks: true,
    ),
  ),
  OrganizationPreset.off => (
    mode: NotificationSourceMode.doNotDisturb,
    options: choice.options,
  ),
  OrganizationPreset.custom => choice,
};

OrganizationChoice setOrganizationItem(
  OrganizationChoice choice,
  OrganizationItem item,
  bool on, {
  required bool fleet,
}) {
  if (fleet && item == OrganizationItem.tasks) return choice;
  // 从显示值开始，避免解除旧模式时顺带打开其他提醒。
  final shown = organizationSwitches(choice, fleet: fleet);
  final chat = item == OrganizationItem.chat ? on : shown.chat;
  final announcement = item == OrganizationItem.announcement
      ? on
      : shown.announcement;
  final tasks = item == OrganizationItem.tasks ? on : shown.tasks;
  NotificationChatMode explicit(bool enabled) =>
      enabled ? NotificationChatMode.enabled : NotificationChatMode.disabled;
  return (
    mode: chat || announcement || tasks
        ? NotificationSourceMode.normal
        : NotificationSourceMode.doNotDisturb,
    options: choice.options.copyWith(
      chat: explicit(chat),
      announcement: explicit(announcement),
      tasks: fleet ? null : tasks,
    ),
  );
}

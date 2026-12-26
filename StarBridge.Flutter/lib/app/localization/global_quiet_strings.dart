import 'package:flutter/widgets.dart';

import 'app_strings.dart';

const _copy = <String, (String, String, String)>{
  'title': ('免打扰', '勿擾', 'Do not disturb'),
  'active': ('免打扰中', '勿擾中', 'Do not disturb is on'),
  'now': ('现在开启', '立即開啟', 'Turn on now'),
  'nowIntro': (
    '立即开启，按默认时长结束。',
    '立即開啟，依預設時長結束。',
    'Starts now and ends after the default duration.',
  ),
  'customEdit': ('修改', '修改', 'Change'),
  'intro': (
    '开启后，新消息不会发出提示音、弹出通知或闪烁任务栏。消息照常接收，免打扰结束时汇总提醒一次。',
    '開啟後，新訊息不會發出提示音、跳出通知或閃爍工作列。訊息照常接收，勿擾結束時彙整提醒一次。',
    "New messages won't play sounds, show pop-ups, or flash the taskbar. They still arrive, and you'll get one summary when Do not disturb ends.",
  ),
  'default': ('默认时长', '預設時長', 'Default duration'),
  'hours1': ('1 小时', '1 小時', '1 hour'),
  'hours2': ('2 小时', '2 小時', '2 hours'),
  'tomorrow8': ('到明早 8:00', '到明早 8:00', 'Until 08:00 tomorrow'),
  'untilOff': ('直到我关闭', '直到我關閉', 'Until I turn it off'),
  'custom': ('自定义…', '自訂…', 'Custom…'),
  'schedules': ('每天定时开启', '每天定時開啟', 'Scheduled hours'),
  'scheduleLink': ('每天定时…', '每天定時…', 'Scheduled hours…'),
  'scheduleIntro': (
    '到点自动开启和关闭。中途手动关闭只跳过本次。',
    '到點自動開啟和關閉。中途手動關閉只跳過本次。',
    'Starts and ends automatically. Turning it off early skips only this occurrence.',
  ),
  'add': ('再加一个时段', '再加一個時段', 'Add a time range'),
  'remove': ('删除时段', '刪除時段', 'Remove time range'),
  'overnight': ('跨天', '跨日', 'Overnight'),
  'rally': ('召集例外', '召集例外', 'Allow rally banners'),
  'rallyIntro': (
    '免打扰时仍显示召集横幅，静音且不闪。',
    '勿擾時仍顯示召集橫幅，靜音且不閃爍。',
    'Show rally banners silently, without flashing.',
  ),
  'dialog': ('免打扰多久', '勿擾多久', 'Do not disturb duration'),
  'byDuration': ('按时长', '按時長', 'For a duration'),
  'byDeadline': ('到某个时间', '到某個時間', 'Until a time'),
  'today': ('今天', '今天', 'Today'),
  'tomorrow': ('明天', '明天', 'Tomorrow'),
  'time': ('时间（24 小时制）', '時間（24 小時制）', 'Time (24-hour)'),
  'hours': ('小时', '小時', 'Hours'),
  'minutes': ('分钟', '分鐘', 'Minutes'),
  'remember': ('下次默认用这个时长', '下次預設使用這個時長', 'Use as my default'),
  'rememberDurationOnly': (
    '只有按时长才能设为默认。',
    '只有按時長才能設為預設。',
    'Only a duration can be saved as your default.',
  ),
  'cancel': ('取消', '取消', 'Cancel'),
  'save': ('保存', '儲存', 'Save'),
  'start': ('开始免打扰', '開始勿擾', 'Start Do not disturb'),
  'trayStart': ('按默认时长开启', '按預設時長開啟', 'Turn on for the default duration'),
  'off': ('关', '關', 'Off'),
  'close': ('关闭', '關閉', 'Turn off'),
  'invalid': ('请选择未来的时间。', '請選擇未來的時間。', 'Choose a future time.'),
  'durationRange': (
    '请选择 1 分钟到 24 小时的时长。',
    '請選擇 1 分鐘到 24 小時的時長。',
    'Choose a duration from 1 minute to 24 hours.',
  ),
  'durationLimit': (
    '时长不能超过 24 小时。请选择 00 分钟或减少小时数。',
    '時長不能超過 24 小時。請選擇 00 分鐘或減少小時數。',
    'The limit is 24 hours. Select 00 minutes or fewer hours.',
  ),
  'failed': (
    '未能更新免打扰，请重试。',
    '無法更新勿擾，請重試。',
    'Could not update Do not disturb. Try again.',
  ),
  'writeConflict': (
    '设置已在别处更改，请重试。',
    '設定已在別處變更，請重試。',
    'Settings changed elsewhere. Try again.',
  ),
  'retry': ('重试', '重試', 'Retry'),
  'unsavedTime': ('未保存的时间 {time}', '未儲存的時間 {time}', 'Unsaved time {time}'),
  'until': ('到 {time}', '到 {time}', 'Until {time}'),
  'scheduledUntil': ('定时到 {time}', '定時到 {time}', 'Scheduled until {time}'),
  'remaining': ('剩 {duration}', '剩 {duration}', '{duration} left'),
  'ends': ('到 {time} 自动关闭', '到 {time} 自動關閉', 'Ends at {time}'),
  'hourCount': ('{n} 小时', '{n} 小時', '{n} hr'),
  'minuteCount': ('{n} 分', '{n} 分', '{n} min'),
  'weekdays': ('一 二 三 四 五 六 日', '一 二 三 四 五 六 日', 'Mon Tue Wed Thu Fri Sat Sun'),
  'from': ('从', '從', 'From'),
  'to': ('到', '到', 'To'),
  'startTimeTitle': ('开始时间', '開始時間', 'Start time'),
  'endTimeTitle': ('结束时间', '結束時間', 'End time'),
};

class GlobalQuietCopy {
  GlobalQuietCopy(this.locale);
  factory GlobalQuietCopy.of(BuildContext context) =>
      GlobalQuietCopy(AppStrings.of(context).locale);

  final Locale locale;

  String text(String key, [String? value]) {
    final labels = _copy[key]!;
    final label = switch (locale) {
      Locale(languageCode: 'en') => labels.$3,
      Locale(countryCode: 'TW') || Locale(scriptCode: 'Hant') => labels.$2,
      _ => labels.$1,
    };
    return value == null
        ? label
        : label.replaceFirst(RegExp(r'\{\w+\}'), value);
  }

  String duration(int totalMinutes) => [
    if (totalMinutes >= 60) text('hourCount', '${totalMinutes ~/ 60}'),
    if (totalMinutes < 60 || totalMinutes % 60 != 0)
      text('minuteCount', '${totalMinutes % 60}'),
  ].join(' ');
}

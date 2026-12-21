import 'package:flutter/widgets.dart';

import 'player_activity_targets.dart';

class PlayerActivityCopy {
  const PlayerActivityCopy(this._locale);
  final Locale _locale;
  bool get english => _locale.languageCode == 'en';
  String call(String cn, String tw, String en) => english
      ? en
      : _locale.countryCode == 'TW' || _locale.scriptCode == 'Hant'
      ? tw
      : cn;

  String get org => call('添加组织', '新增組織', 'Add organization');
  String get person => call('添加好友', '新增好友', 'Add friend');
  String get room => call('当前房间成员', '目前房間成員', 'Current room members');
  String get friend => call('好友', '好友', 'Friend');
  String members(int n) =>
      call('$n 人', '$n 人', n == 1 ? '1 member' : '$n members');
  String event(ActivityEvent event) => switch (event) {
    ActivityEvent.online => call('上线', '上線', 'Online'),
    ActivityEvent.offline => call('离线', '離線', 'Offline'),
    ActivityEvent.startedGame => call('开始游戏', '開始遊戲', 'Game started'),
    ActivityEvent.stoppedGame => call('结束游戏', '結束遊戲', 'Game ended'),
  };

  String summary(ActivityTargetRule row) {
    if (!row.enabled || row.events.isEmpty) {
      return call('不提醒', '不提醒', 'No notifications');
    }
    final labels = ActivityEvent.values.where(row.events.contains).map(event);
    return english
        ? labels.join(', ')
        : "${labels.join('、')}${call('时提醒', '時提醒', '')}";
  }

  String organizations(int total, int exceptions) {
    final n = total - exceptions;
    final count = n == 1 ? '1 organization' : '$n organizations';
    return exceptions == 0
        ? call('$n 个组织', '$n 個組織', count)
        : call('其余 $n 个组织', '其餘 $n 個組織', '$count remaining');
  }
}

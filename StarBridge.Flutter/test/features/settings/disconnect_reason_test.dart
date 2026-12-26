import 'package:flutter/widgets.dart' hide LocalHistoryEntry;
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/settings/local_event_history.dart';
import 'package:starbridge_flutter/features/settings/local_event_presentation.dart';

LocalHistoryEntry row(int? code, String? kind, {bool stopped = false}) =>
    LocalHistoryEntry(
      id: 'fixture',
      at: DateTime.utc(2026, 1, 1),
      category: stopped ? 'session' : 'server',
      eventType: stopped ? 'GameStopped' : 'ServerLeft',
      title: stopped ? '检测到星际公民退出' : '已离开游戏服务器',
      detail: stopped ? '来源：本机进程监控' : '服务器标识已清空',
      reasonCode: code,
      reasonKind: kind,
    );

void main() {
  for (final (locale, idle, menu, left, other, exit) in [
    (
      const Locale('zh', 'CN'),
      '挂机时间过长，被服务器断开（30028）',
      '返回主菜单（30016）',
      '已离开游戏服务器（30016）',
      '与服务器断开（错误码 41013）',
      '检测到星际公民退出',
    ),
    (
      const Locale('zh', 'TW'),
      '掛機時間過長，被伺服器斷開（30028）',
      '返回主選單（30016）',
      '已離開遊戲伺服器（30016）',
      '與伺服器斷開（錯誤碼 41013）',
      '偵測到星際公民結束',
    ),
    (
      const Locale('en', 'US'),
      'Disconnected by the server due to inactivity (30028)',
      'Returned to the main menu (30016)',
      'Left the game server (30016)',
      'Disconnected from the server (error code 41013)',
      'Star Citizen stopped',
    ),
  ]) {
    final strings = AppStrings.resolve(locale);
    test('ServerLeft reasons $locale', () {
      for (final (code, kind, expected) in [
        (30028, 'inactive', idle),
        (30016, 'menu', menu),
        (30016, 'requested', left),
        (41013, 'unknown', other),
      ]) {
        final entry = collapseEventRows([row(code, kind)]).single.$1;
        expect(eventTitleText(entry, strings), expected);
        expect(eventDetailText(entry, strings), isEmpty);
      }
    });
    test('GameStopped reason $locale', () {
      final entry = row(30028, 'inactive', stopped: true);
      expect(eventTitleText(entry, strings), exit);
      expect(eventDetailText(entry, strings).split('\n'), ['来源：本机进程监控', idle]);
    });
  }
  test('legacy history keeps title and detail', () {
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    final entry = row(null, null);
    expect(eventTitleText(entry, strings), entry.title);
    expect(eventDetailText(entry, strings), entry.detail);
  });
}

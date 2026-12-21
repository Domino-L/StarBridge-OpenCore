import 'package:flutter/material.dart' hide LocalHistoryEntry;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/game_log/contract_records.dart';
import 'package:starbridge_flutter/features/settings/local_event_history.dart';

const rawMission = 'MISSION_QT_Quantum_Beacon_926102885050';
final eventAt = DateTime(2026, 12, 2, 19, 11, 25);

LocalHistoryEntry eventRow(
  String category,
  String title, {
  String id = 'sample',
  String detail = '',
  String type = 'Synthetic',
  DateTime? at,
}) => LocalHistoryEntry(
  id: id,
  at: at ?? eventAt,
  category: category,
  eventType: type,
  title: title,
  detail: detail,
);

final eventSamples = [
  eventRow(
    'location',
    '本地玩家 设置导航目标：$rawMission',
    id: 'mission',
    detail: '原始地点标识：$rawMission',
  ),
  eventRow('location', '位置更新：微科星 (microTech)', id: 'planet', detail: '当前位置已确认'),
  eventRow('location', '本地玩家 设置导航：微科星 → 量子信标', id: 'route-1'),
  eventRow('location', '本地玩家 设置导航：微科星 → 量子信标', id: 'route-2'),
  eventRow(
    'session',
    '检测到 Star Citizen 启动',
    id: 'session',
    detail: '来源：本机进程监控',
  ),
  eventRow('identity', '已识别本地玩家', id: 'identity', detail: '游戏身份已确认'),
  eventRow('server', '已连接游戏服务器', id: 'server', detail: '服务器状态已更新'),
  eventRow('ship', '本地玩家 进入驾驶位：北极星', id: 'ship', detail: '舰船状态已更新'),
  eventRow('life', '本地玩家 已被救起，恢复行动', id: 'life', detail: '生命状态已更新'),
  eventRow(
    'contract',
    '合约完成：战斗挑战 - 场景 1',
    id: 'contract',
    type: 'ContractEnded',
    detail: '接单到完成 0 小时 12 分',
  ),
  eventRow('other', '已更新本地记录', id: 'other', detail: '历史记录已保存'),
  eventRow('session', '检测到 Star Citizen 退出', id: 'exit'),
  eventRow('location', '已抵达导航目标：量子信标', id: 'arrival'),
];

final contractSample = ContractLogRecord(
  kind: 'ContractCompleted',
  createdAt: eventAt,
  count: 1,
  displayName: '一名队友',
  contractTitle: '战斗挑战 - 场景 1',
  elapsedSeconds: 760,
  joined: true,
  previousSeconds: 902,
);

class EventSamplePort implements LocalHistoryPort {
  EventSamplePort({this.rows, this.total = 300});
  final List<LocalHistoryEntry>? rows;
  final int total;
  @override
  Future<LocalHistoryPage> read({
    required String category,
    required int offset,
    required int pageSize,
    String? revision,
  }) async => LocalHistoryPage(
    state: 'ready',
    totalCount: total,
    filteredCount: total,
    offset: offset,
    pageSize: pageSize,
    hasMore: offset + pageSize < total,
    revision: 'A' * 64,
    entries: rows ?? pageRows(offset, pageSize, total),
  );
}

/// A page holds exactly as many rows as the totals say: the samples first,
/// then distinct filler rows, so range, page and page count agree.
List<LocalHistoryEntry> pageRows(int offset, int pageSize, int total) {
  final count = (total - offset).clamp(0, pageSize);
  return [
    for (var i = 0; i < count; i++)
      i < eventSamples.length
          ? eventSamples[i]
          : eventRow(
              'other',
              '已更新本地记录',
              id: 'filler-${offset + i}',
              detail: '历史记录已保存',
              at: eventAt.subtract(Duration(minutes: offset + i)),
            ),
  ];
}

class ContractSamplePort implements ContractRecordsPort {
  @override
  Future<ContractRecordsView> read() async =>
      ContractRecordsView('ready', [contractSample]);
}

Widget eventLogApp(
  Widget child, {
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode mode = AppearanceMode.dark,
}) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, mode)
      .tokens;
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: child),
  );
}

import 'overlay_workspace_appearance_table.dart';

import 'package:flutter/foundation.dart';

import 'overlay_workspace_visor_specs.dart';

enum OverlayWorkspaceUnit {
  seconds,
  percent,
  pixels,
  count,
  degrees,

  /// Visor design units, shown as pixels at 2560x1440 and medium size.
  visorPixels,
  none,
}

enum OverlayWorkspaceFieldKind {
  toggle,
  choice,
  readOnlyChoice,
  numberChoice,
  number,
  color,
  eventTypes,
  eventDurations,
  hotkey,
}

@immutable
final class OverlayWorkspaceFieldSpec {
  const OverlayWorkspaceFieldSpec(
    this.field,
    this.group,
    this.kind,
    this.labelZh, {
    this.options = const [],
    this.selectableOptions = const [],
    this.numberOptions = const [],
    this.minimum = 0,
    this.maximum = 1,
    this.divisions,
    this.userVisible = true,
    this.unit = OverlayWorkspaceUnit.none,
  });

  final String field;
  final String group;
  final OverlayWorkspaceFieldKind kind;
  final String labelZh;
  final List<String> options;
  final List<String> selectableOptions;
  final List<num> numberOptions;
  final double minimum;
  final double maximum;
  final int? divisions;
  final bool userVisible;
  final OverlayWorkspaceUnit unit;
}

const overlayWorkspaceGroupOrder = <String>[
  'global',
  'notice',
  'fleetOverview',
  'members',
  'chat',
  'events',
  'crosshair',
  'appearance',
  'startup',
];

/// The groups the settings page and the fullscreen editor list. The fleet
/// overview has no group of its own (11-10 "舰队总览 隐藏", 11-12 "为什么浮层
/// 那里还有单独的舰队总览设置"): the visor shows it on top of the members.
const overlayWorkspaceNavigationGroupOrder = <String>[
  'global',
  'notice',
  'members',
  'chat',
  'events',
  'crosshair',
  'startup',
];

final overlayWorkspaceFieldSpecs = <OverlayWorkspaceFieldSpec>[
  OverlayWorkspaceFieldSpec(
    'memberNameMode',
    'members',
    OverlayWorkspaceFieldKind.choice,
    '成员名称',
    options: ['CallsignAndGameName', 'CallsignOnly', 'GameNameOnly'],
  ),
  OverlayWorkspaceFieldSpec(
    'hideOfflineMembers',
    'members',
    OverlayWorkspaceFieldKind.toggle,
    '隐藏离线成员',
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'hideSquadIcons',
    'fleetOverview',
    OverlayWorkspaceFieldKind.toggle,
    '隐藏小队图标',
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'enableTrayMode',
    'startup',
    OverlayWorkspaceFieldKind.toggle,
    '启用托盘模式',
    // Compatibility-only: minimizing the main window never hides the overlay.
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'opacity',
    'global',
    OverlayWorkspaceFieldKind.number,
    '浮层整体不透明度',
    minimum: 0.15,
    maximum: 1,
    unit: OverlayWorkspaceUnit.percent,
    // retired 11-12 ("这是之前遗留的废弃项"): saved and read as before, never
    // shown, and the overlay draws full whatever it holds
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'showNotice',
    'notice',
    OverlayWorkspaceFieldKind.toggle,
    '显示召集与提醒',
  ),
  OverlayWorkspaceFieldSpec(
    'showSquads',
    'fleetOverview',
    OverlayWorkspaceFieldKind.toggle,
    '显示舰队总览',
  ),
  OverlayWorkspaceFieldSpec(
    'showMembers',
    'members',
    OverlayWorkspaceFieldKind.toggle,
    '显示成员',
  ),
  OverlayWorkspaceFieldSpec(
    'hideMemberOnlineStatus',
    'members',
    OverlayWorkspaceFieldKind.toggle,
    '隐藏成员在线状态',
  ),
  OverlayWorkspaceFieldSpec(
    'squadStatusDisplayMode',
    'fleetOverview',
    OverlayWorkspaceFieldKind.choice,
    '小队状态显示',
    options: ['Auto', 'Compact', 'Detailed'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'hideSelfMember',
    'members',
    OverlayWorkspaceFieldKind.toggle,
    '在成员列表中隐藏自己',
  ),
  OverlayWorkspaceFieldSpec(
    'memberPriorityMode',
    'members',
    OverlayWorkspaceFieldKind.choice,
    '成员排序优先项',
    options: ['Default', 'Self', 'SquadCommander'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'memberScopeMode',
    'members',
    OverlayWorkspaceFieldKind.choice,
    '成员显示范围',
    options: ['CurrentSquad', 'AllFleet', 'OtherSquads'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'memberNameColumnRatio',
    'members',
    OverlayWorkspaceFieldKind.number,
    '成员名称列宽',
    minimum: 0.18,
    maximum: 0.82,
    divisions: 64,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'scenePreference',
    'startup',
    OverlayWorkspaceFieldKind.choice,
    '默认信息场景',
    options: ['Auto', 'Fleet', 'PartyRoom'],
  ),

  OverlayWorkspaceFieldSpec(
    'skin',
    'appearance',
    OverlayWorkspaceFieldKind.choice,
    '界面皮肤',
    options: [
      'Default',
      'NightShadow',
      'Verdict',
      'HajiCitizen',
      'Visor',
      'NightfallSignal',
    ],
    // 0.7.3 overlay v2: the visor; 0.7.4 adds 夜影 (saved as the visor plus
    // requestedSkin NightShadow). The others return when redone for v2.
    selectableOptions: overlaySelectableAppearanceIds,
  ),
  OverlayWorkspaceFieldSpec(
    'theme',
    'global',
    OverlayWorkspaceFieldKind.choice,
    '主题色',
    options: [
      'Default',
      'Anvil',
      'Drake',
      'Argo',
      'Mirai',
      'Crusader',
      'Aegis',
      'Rsi',
      'Origin',
      'Aopoa',
      'Esperia',
      'Gatac',
      'Musashi',
      'NightShadow',
      'Verdict',
    ],
    selectableOptions: [
      'Default',
      'Anvil',
      'Drake',
      'Argo',
      'Musashi',
      'Mirai',
      'Crusader',
      'Aegis',
      'Rsi',
      'Origin',
      'Aopoa',
      'Esperia',
      'Gatac',
    ],
  ),
  OverlayWorkspaceFieldSpec(
    'autoThemeByShip',
    'global',
    OverlayWorkspaceFieldKind.toggle,
    '根据当前舰船自动切换主题',
  ),
  // 0.7.3 visor projection (overlay_workspace_visor_specs.dart).
  ...overlayWorkspaceVisorFieldSpecs,
  OverlayWorkspaceFieldSpec(
    'nightShadowBloom',
    'appearance',
    OverlayWorkspaceFieldKind.choice,
    '暗影主题辉光',
    options: ['Off', 'Standard', 'Strong'],
    // Kept in the bridge settings schema for older hosts and saved presets.
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'animationFrameRate',
    'global',
    OverlayWorkspaceFieldKind.choice,
    '浮层动画帧率',
    options: ['Off', 'Fps30', 'Fps60', 'Fps120'],
  ),
  OverlayWorkspaceFieldSpec(
    'requestedSkin',
    'appearance',
    OverlayWorkspaceFieldKind.choice,
    '指定皮肤',
    options: [
      'Default',
      'NightShadow',
      'Verdict',
      'HajiCitizen',
      'Visor',
      'NightfallSignal',
    ],
    userVisible: false,
  ),

  OverlayWorkspaceFieldSpec(
    'showCrosshair',
    'crosshair',
    OverlayWorkspaceFieldKind.toggle,
    '显示准星',
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairMode',
    'crosshair',
    OverlayWorkspaceFieldKind.choice,
    '准星样式',
    options: ['Cross', 'Dot', 'Circle', 'TShape'],
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairUseThemeColor',
    'crosshair',
    OverlayWorkspaceFieldKind.toggle,
    '准星跟随主题色',
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairColor',
    'crosshair',
    OverlayWorkspaceFieldKind.color,
    '准星颜色',
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairSize',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '准星尺寸',
    minimum: 8,
    maximum: 240,
    unit: OverlayWorkspaceUnit.pixels,
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairThickness',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '准星线宽',
    minimum: 1,
    maximum: 8,
    unit: OverlayWorkspaceUnit.pixels,
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairOpacity',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '准星不透明度',
    minimum: 0.2,
    maximum: 1,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairShowCenterMark',
    'crosshair',
    OverlayWorkspaceFieldKind.toggle,
    '显示准星中心点',
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairCenterMarkSize',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '中心点尺寸',
    maximum: 18,
    unit: OverlayWorkspaceUnit.pixels,
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairGap',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '准星中心间距',
    minimum: 6,
    maximum: 28,
    unit: OverlayWorkspaceUnit.pixels,
  ),
  OverlayWorkspaceFieldSpec(
    'crosshairOutlineOpacity',
    'crosshair',
    OverlayWorkspaceFieldKind.number,
    '准星描边不透明度',
    maximum: 0.8,
    unit: OverlayWorkspaceUnit.percent,
  ),

  OverlayWorkspaceFieldSpec(
    'enableStartupTransition',
    'global',
    OverlayWorkspaceFieldKind.toggle,
    '显示浮层启动效果',
  ),
  OverlayWorkspaceFieldSpec(
    'startupTransitionStyle',
    'startup',
    OverlayWorkspaceFieldKind.readOnlyChoice,
    '启动效果样式',
    options: [
      'BridgeTerminal',
      'NightShadowFlowField',
      'NightShadowSilentAssassination',
      'NightShadowBlackCurtainTear',
      'NightShadowBladeCurtainUnfold',
      'NightShadowCrimsonFold',
      'VerdictProtocol',
    ],
    selectableOptions: ['BridgeTerminal'],
  ),
  OverlayWorkspaceFieldSpec(
    'autoFocusGameWindowOnOpen',
    'global',
    OverlayWorkspaceFieldKind.toggle,
    '打开浮层后返回游戏',
  ),
  OverlayWorkspaceFieldSpec(
    'startupTransitionFollowOverlayTheme',
    'startup',
    OverlayWorkspaceFieldKind.toggle,
    '启动效果跟随浮层主题',
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'startupTransitionFrameRate',
    'global',
    OverlayWorkspaceFieldKind.choice,
    '启动效果帧率',
    options: ['Fps30', 'Fps45', 'Fps60', 'Fps120'],
  ),
  OverlayWorkspaceFieldSpec(
    'autoOpenOverlayOnGameStart',
    'startup',
    OverlayWorkspaceFieldKind.toggle,
    '游戏启动时自动打开浮层',
  ),
  OverlayWorkspaceFieldSpec(
    'autoOpenOverlayOnGameForeground',
    'startup',
    OverlayWorkspaceFieldKind.toggle,
    '进入游戏窗口时自动打开浮层',
  ),
  OverlayWorkspaceFieldSpec(
    'autoCloseOverlayOnGameBackground',
    'startup',
    OverlayWorkspaceFieldKind.toggle,
    '离开游戏窗口时自动关闭浮层',
  ),
  OverlayWorkspaceFieldSpec(
    'skipStartupTransitionWhenGameForeground',
    'global',
    OverlayWorkspaceFieldKind.toggle,
    '游戏已在前台时跳过启动效果',
  ),

  OverlayWorkspaceFieldSpec(
    'showEventNotifications',
    'events',
    OverlayWorkspaceFieldKind.toggle,
    '显示事件',
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationSide',
    'events',
    OverlayWorkspaceFieldKind.choice,
    '事件出现位置',
    options: ['Left', 'Right'],
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationDurationSeconds',
    'events',
    OverlayWorkspaceFieldKind.number,
    '默认事件停留时间',
    minimum: 1,
    maximum: 12,
    unit: OverlayWorkspaceUnit.seconds,
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationY',
    'events',
    OverlayWorkspaceFieldKind.number,
    '事件垂直位置',
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationTypes',
    'events',
    OverlayWorkspaceFieldKind.eventTypes,
    '显示哪些事件',
  ),
  OverlayWorkspaceFieldSpec(
    'contractEventTypes',
    'events',
    OverlayWorkspaceFieldKind.eventTypes,
    '合约事件条目',
    userVisible: false, // Rendered inside the Contracts category.
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationMaxVisibleCount',
    'events',
    OverlayWorkspaceFieldKind.numberChoice,
    '同时显示事件数',
    numberOptions: [1, 2, 3, 4, 5],
    minimum: 1,
    maximum: 5,
    unit: OverlayWorkspaceUnit.count,
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationPinImportant',
    'events',
    OverlayWorkspaceFieldKind.toggle,
    '优先保留重要事件',
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationAnimationSpeed',
    'events',
    OverlayWorkspaceFieldKind.choice,
    '事件动画速度',
    options: ['Slow', 'Normal', 'Fast'],
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationDurations',
    'events',
    OverlayWorkspaceFieldKind.eventDurations,
    '各类事件停留时间',
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationTextOpacity',
    'events',
    OverlayWorkspaceFieldKind.number,
    '事件文字不透明度',
    minimum: 0.15,
    maximum: 1,
    divisions: 85,
    userVisible: false,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationBackgroundOpacity',
    'events',
    OverlayWorkspaceFieldKind.number,
    '事件背景不透明度',
    userVisible: false,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'eventNotificationDecorationOpacity',
    'events',
    OverlayWorkspaceFieldKind.number,
    '外观装饰不透明度',
    userVisible: false,
    unit: OverlayWorkspaceUnit.percent,
  ),
  // Calm display has its own block under the module opacity controls of the
  // overview, members and chat modules (OverlayCalmDisplayControls).
  OverlayWorkspaceFieldSpec(
    'calmDisplay',
    'global',
    OverlayWorkspaceFieldKind.choice,
    '安静显示',
    options: ['Unset', 'Off', 'On'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'calmWaitSeconds',
    'global',
    OverlayWorkspaceFieldKind.numberChoice,
    '无变化多久后淡出',
    numberOptions: [5, 10, 20, 30],
    userVisible: false,
    unit: OverlayWorkspaceUnit.seconds,
  ),
  OverlayWorkspaceFieldSpec(
    'calmIdleOpacity',
    'global',
    OverlayWorkspaceFieldKind.number,
    '空闲时不透明度',
    userVisible: false,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'calmLitOpacity',
    'global',
    OverlayWorkspaceFieldKind.number,
    '点亮时不透明度',
    userVisible: false,
    unit: OverlayWorkspaceUnit.percent,
  ),
  OverlayWorkspaceFieldSpec(
    'calmLightWhen',
    'global',
    OverlayWorkspaceFieldKind.choice,
    '点亮时机',
    options: ['Relevant', 'Any'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'calmPeekHotkey',
    'global',
    OverlayWorkspaceFieldKind.hotkey,
    '按住查看',
    userVisible: false,
  ),

  OverlayWorkspaceFieldSpec(
    'showChat',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示聊天',
  ),
  OverlayWorkspaceFieldSpec(
    'chatDisplayMode',
    'chat',
    OverlayWorkspaceFieldKind.choice,
    '聊天显示方式',
    options: ['MessageList', 'FullScreenBarrage'],
  ),
  OverlayWorkspaceFieldSpec(
    'chatSide',
    'chat',
    OverlayWorkspaceFieldKind.choice,
    '聊天出现位置',
    options: ['Left', 'Right'],
    userVisible: false,
  ),
  OverlayWorkspaceFieldSpec(
    'chatMaxVisibleCount',
    'chat',
    OverlayWorkspaceFieldKind.number,
    '同时显示消息数',
    minimum: 1,
    maximum: 8,
    divisions: 7,
    // shown (11-10 settings comparison: "同时显示消息数现在显示出来"): the
    // visor's message list keeps this many lines
    unit: OverlayWorkspaceUnit.count,
  ),
  OverlayWorkspaceFieldSpec(
    'chatDurationSeconds',
    'chat',
    OverlayWorkspaceFieldKind.numberChoice,
    '弹幕速度',
    numberOptions: [6, 8, 12, 16, 20],
    minimum: 6,
    maximum: 20,
  ),
  OverlayWorkspaceFieldSpec(
    'chatShowSender',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示发送者',
  ),
  OverlayWorkspaceFieldSpec(
    'chatShowTimestamp',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示发送时间',
  ),
  OverlayWorkspaceFieldSpec(
    'chatShowSystemMessages',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示系统消息',
  ),
  OverlayWorkspaceFieldSpec(
    'chatHideSelfMessages',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '隐藏自己发送的消息',
  ),
  OverlayWorkspaceFieldSpec(
    'chatBarrageFontSize',
    'chat',
    OverlayWorkspaceFieldKind.numberChoice,
    '弹幕字号',
    numberOptions: [14, 16, 20, 24],
    minimum: 14,
    maximum: 24,
  ),
  OverlayWorkspaceFieldSpec(
    'chatBarrageRegion',
    'chat',
    OverlayWorkspaceFieldKind.choice,
    '弹幕区域',
    options: ['Upper', 'UpperMiddle', 'FullScreen'],
  ),
  OverlayWorkspaceFieldSpec(
    'chatBarrageDensity',
    'chat',
    OverlayWorkspaceFieldKind.choice,
    '弹幕密度',
    options: ['Sparse', 'Standard', 'Dense'],
  ),
  OverlayWorkspaceFieldSpec(
    'chatBarrageAvoidCenter',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '弹幕避开屏幕中心',
  ),
  OverlayWorkspaceFieldSpec(
    'chatTextEdgeStrength',
    'look.chat',
    OverlayWorkspaceFieldKind.choice,
    '聊天文字描边',
    options: ['Off', 'Light', 'Standard', 'Strong'],
  ),

  // direct messages pop up whatever the rally block does; with the DM badge
  // gone they are chat settings (11-13 user)
  OverlayWorkspaceFieldSpec(
    'communicationFriendEvents',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示私信提醒',
  ),
  OverlayWorkspaceFieldSpec(
    'communicationMessagePreview',
    'chat',
    OverlayWorkspaceFieldKind.toggle,
    '显示消息内容预览',
  ),
  OverlayWorkspaceFieldSpec(
    'communicationEventDurationSeconds',
    'notice',
    OverlayWorkspaceFieldKind.number,
    '提醒停留时间',
    minimum: 2,
    maximum: 12,
    divisions: 40,
    unit: OverlayWorkspaceUnit.seconds,
  ),
  OverlayWorkspaceFieldSpec(
    'fleetChatScope',
    'notice',
    OverlayWorkspaceFieldKind.choice,
    '舰队聊天范围',
    options: ['Fleet'],
    userVisible: false,
  ),
];

const overlayWorkspaceRetiredFields = <String>{
  'hideMissionWhenIdle',
  'showMission',
};

const overlayEventTypes = <(int, String)>[
  (1, '成员上线与离线'),
  (2, '成员服务器变化'),
  (4, '进入相同服务器'),
  (8, '舰船变化'),
  (16, '位置变化'),
  (128, '在线成员汇总'),
  (256, '主服务器变化'),
  (512, '死亡与重生'),
  (2048, '合约'),
];

const overlayDurationFields = <(String, String)>[
  ('memberPresence', '成员上线与离线'),
  ('memberServer', '成员服务器变化'),
  ('sameServer', '进入相同服务器'),
  ('shipChange', '舰船变化'),
  ('locationChange', '位置变化'),
  ('onlineSummary', '在线成员汇总'),
  ('primaryServer', '主服务器变化'),
  ('deathAndRespawn', '死亡与重生'),
];

const overlayContractEventDefault = 7;
const overlayContractEventMask = 127;
const overlayContractCategoryBit = 2048;
const overlayContractEventOptions = <(int, String)>[
  (1, 'teammates'),
  (2, 'completed'),
  (4, 'failed'),
  (8, 'abandoned'),
  (16, 'ended'),
  (32, 'accepted'),
  (64, 'limitReached'),
];

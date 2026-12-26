import '../../onboarding/first_use_setup_entry.dart';

import 'package:flutter/widgets.dart';

import '../../../app/localization/app_strings.dart';
import '../settings_models.dart';
import 'settings_search_results.dart';

/// Static settings metadata only. Never reads account or social content.
class SettingsSearchEntry {
  const SettingsSearchEntry(
    this.rowId,
    this.section,
    this.titleKey,
    this.groupKey, [
    this.aliases = const [],
  ]);
  final String? rowId;
  final SettingsSection section;
  final String titleKey;
  final String groupKey;
  final List<String> aliases;
}

const _general = SettingsSection.generalData;
const _personal = SettingsSection.personalization;
const _data = SettingsSection.dataRecords;
const _help = SettingsSection.aboutLegal;

const settingsSearchIndex = <SettingsSearchEntry>[
  SettingsSearchEntry(
    null,
    _general,
    'settings.generalData',
    'settings.generalData',
    ['常规与数据', '一般與資料', 'General & data'],
  ),
  SettingsSearchEntry(
    null,
    _personal,
    'settings.personalization',
    'settings.personalization',
    ['外观', '外觀', 'Appearance', '个性化', '個人化'],
  ),
  SettingsSearchEntry(
    null,
    _data,
    'settings.dataRecords',
    'settings.dataRecords',
    ['数据', '資料', 'records'],
  ),
  SettingsSearchEntry(
    null,
    SettingsSection.accountIdentity,
    'settings.accountIdentity',
    'settings.accountIdentity',
    ['账号', '帳號', 'account', '身份', '識別', 'identity'],
  ),
  SettingsSearchEntry(
    null,
    SettingsSection.syncPrivacy,
    'settings.syncPrivacy',
    'settings.syncPrivacy',
    ['同步与隐私', '同步與隱私', 'Sync & privacy', '共享', '分享', 'sharing'],
  ),
  SettingsSearchEntry(
    null,
    SettingsSection.notifications,
    'settings.notifications',
    'settings.notifications',
    ['提醒设置', '提醒設定', 'Notification settings', '通知', 'notifications'],
  ),
  SettingsSearchEntry(
    null,
    SettingsSection.screenReading,
    'settings.screenReading',
    'settings.screenReading',
    ['屏幕', '螢幕', 'screen', 'OCR'],
  ),
  SettingsSearchEntry(
    null,
    SettingsSection.diagnostics,
    'settings.diagnostics',
    'settings.diagnostics',
    ['诊断', '診斷', 'diagnostics', '维护', '維護', 'maintenance'],
  ),
  SettingsSearchEntry(
    null,
    _help,
    'settings.aboutLegal',
    'settings.aboutLegal',
    ['帮助', '說明', 'help', '支持', '支援', 'support'],
  ),
  SettingsSearchEntry(
    'general-language',
    _general,
    'settings.general.language.title',
    'settings.v2.group.language',
    ['语言', '語言', 'language', 'English', '中文'],
  ),
  SettingsSearchEntry(
    'general-launch-at-startup',
    _general,
    'settings.general.behavior.launch.title',
    'settings.general.behavior.title',
    ['开机', '開機', 'startup'],
  ),
  SettingsSearchEntry(
    'general-close-behavior',
    _general,
    'settings.general.behavior.close.title',
    'settings.general.behavior.title',
    ['关闭', '關閉', 'close', '托盘', '系統匣', 'tray'],
  ),
  SettingsSearchEntry(
    'general-startup-behavior',
    _general,
    'settings.general.behavior.startup.title',
    'settings.general.behavior.title',
    ['启动', '啟動', 'launch', '最小化', 'minimize'],
  ),
  SettingsSearchEntry(
    'general-tray-left-click',
    _general,
    'settings.general.behavior.trayLeftClick.title',
    'settings.general.behavior.title',
    ['托盘', '系統匣', 'tray'],
  ),
  SettingsSearchEntry(
    'general-exit-application',
    _general,
    'settings.general.behavior.exitNow',
    'settings.general.behavior.title',
    ['退出', '結束', 'quit', 'exit'],
  ),
  SettingsSearchEntry(
    'general-sidebar-hover-peek',
    _general,
    'settings.sidebarHoverPeek',
    'settings.v2.group.sidebar',
    ['侧栏', '側欄', 'sidebar', '悬停', '停留', 'hover'],
  ),
  SettingsSearchEntry(
    'general-organization-presence',
    _general,
    'settings.v2.organizationPresence.title',
    'settings.v2.group.sidebar',
    ['在线人数', '線上人數', 'online count'],
  ),
  SettingsSearchEntry(
    'settings-scm-route-mode',
    _general,
    'settings.search.route',
    'settings.v2.group.network',
    ['线路', '線路', 'route', '网络', '網路', 'network'],
  ),
  SettingsSearchEntry(
    'guide-settings',
    _general,
    'settings.search.guide',
    'settings.search.guide',
    ['引导', '導覽', 'guide', '清单', '清單', 'checklist', 'tips'],
  ),
  SettingsSearchEntry(
    'general-overlay-link',
    _general,
    'navigation.overlay',
    'settings.v2.group.overlay',
    ['浮层', '浮層', 'overlay', '快捷键', '快速鍵', 'hotkeys'],
  ),
  SettingsSearchEntry(
    'general-appearance-mode',
    _personal,
    'settings.v2.group.appearance',
    'settings.v2.group.appearance',
    [
      '外观',
      '外觀',
      'appearance',
      '主题',
      '主題',
      'theme',
      '深色',
      '淺色',
      '浅色',
      'dark',
      'light',
      '客户端配色',
      '客戶端配色',
      'client colours',
    ],
  ),
  SettingsSearchEntry(
    'general-holiday-appearance',
    _personal,
    'settings.general.holiday.title',
    'settings.v2.group.decor',
    ['节日', '節日', 'holiday'],
  ),
  SettingsSearchEntry(
    'settings-chat-bubble',
    _personal,
    'settings.search.chatBubble',
    'settings.v2.group.decor',
    ['气泡', '氣泡', 'bubble'],
  ),
  SettingsSearchEntry(
    'general-interaction-style',
    _personal,
    'settings.general.interaction.title',
    'settings.v2.group.motion',
    ['交互', '互動', 'interaction'],
  ),
  SettingsSearchEntry(
    'general-reduce-motion',
    _personal,
    'settings.general.motion.reduce',
    'settings.v2.group.motion',
    ['动画', '動畫', 'animation', 'motion'],
  ),
  SettingsSearchEntry(
    'general-performance-mode',
    _personal,
    'settings.general.performance.title',
    'settings.v2.group.motion',
    ['性能', '效能', 'performance'],
  ),
  SettingsSearchEntry(
    'gameplay-time-record-switch',
    _data,
    'gameplay.recordSwitch',
    'gameplay.title',
    ['游戏时长', '遊戲時長', 'playtime', 'recording'],
  ),
  SettingsSearchEntry(
    'gameplay-time-total',
    _data,
    'gameplay.localTotal',
    'gameplay.title',
    ['本机时长', '本機時長', 'local playtime'],
  ),
  SettingsSearchEntry(
    'gameplay-time-account-total',
    _data,
    'gameplay.accountTotalLabel',
    'gameplay.title',
    ['总时长', '總時長', 'total playtime'],
  ),
  SettingsSearchEntry(
    'gameplay-time-explanation',
    _data,
    'gameplay.explanationTitle',
    'gameplay.title',
    ['统计说明', '統計說明', 'explanation'],
  ),
  SettingsSearchEntry(
    'gameplay-history',
    _data,
    'gameplay.historyTitle',
    'gameplay.title',
    ['历史时长', '歷史時長', 'history', 'import'],
  ),
  SettingsSearchEntry(
    'gameplay-reset',
    _data,
    'gameplay.reset.action',
    'gameplay.title',
    ['重置', '重設', 'reset'],
  ),
  SettingsSearchEntry(
    'local-records-switch',
    _data,
    'localRecords.switch',
    'gameplay.title',
    ['本机记录', '本機記錄', 'local records'],
  ),
  SettingsSearchEntry(
    'open-local-records',
    _data,
    'localRecords.view',
    'gameplay.title',
    ['详细记录', '詳細記錄', 'details'],
  ),
  SettingsSearchEntry(
    'local-data-management',
    _data,
    'settings.capability.localData.title',
    'settings.v2.group.localData',
    ['数据管理', '資料管理', 'data management'],
  ),
  SettingsSearchEntry(
    'local-data-storage',
    _data,
    'settings.capability.dataStorage.title',
    'settings.v2.group.localData',
    ['保存位置', '儲存位置', 'storage', 'folder'],
  ),
  SettingsSearchEntry(
    'wallpaper-storage',
    _data,
    'profile.wallpaper.storage',
    'settings.v2.group.localData',
    ['背景缓存', '背景快取', 'wallpaper', 'cache'],
  ),
  SettingsSearchEntry(
    'settings-wallpaper-line',
    _data,
    'profile.wallpaper.route',
    'settings.v2.group.wallpaper',
    ['背景下载', '背景下載', 'wallpaper', 'download'],
  ),
  SettingsSearchEntry(
    'settings-wallpaper-auto-pack',
    _data,
    'profile.wallpaper.autoPack',
    'settings.v2.group.wallpaper',
    ['自动下载', '自動下載', 'auto download'],
  ),
  SettingsSearchEntry(
    'entitlement-redemption',
    SettingsSection.accountIdentity,
    'settings.capability.redemption.title',
    'settings.v2.group.entitlements',
    ['兑换码', '兌換碼', 'redeem', 'redemption code'],
  ),
  SettingsSearchEntry(
    'diagnostics-run',
    SettingsSection.diagnostics,
    'settings.v2.diagnostics.check',
    'settings.v2.diagnostics.runtime',
    ['复制安全摘要', '複製安全摘要', 'Copy safe summary'],
  ),
  SettingsSearchEntry(
    'settings-capability-runtime-status',
    SettingsSection.diagnostics,
    'settings.v2.diagnostics.details',
    'settings.v2.diagnostics.runtime',
  ),
  SettingsSearchEntry(
    'maintenance-open-folder',
    SettingsSection.diagnostics,
    'settings.v2.diagnostics.folder',
    'settings.v2.diagnostics.maintenance',
  ),
  SettingsSearchEntry(
    'maintenance-clear-cache',
    SettingsSection.diagnostics,
    'settings.v2.diagnostics.cache',
    'settings.v2.diagnostics.maintenance',
  ),
  SettingsSearchEntry(
    'flutter-installation-scan',
    SettingsSection.diagnostics,
    'settings.v2.diagnostics.installation',
    'settings.v2.diagnostics.maintenance',
  ),
  SettingsSearchEntry(
    'help-updates',
    _help,
    'settings.capability.updates.title',
    'settings.aboutLegal',
    ['应用更新', '應用程式更新', 'app updates', 'version'],
  ),
  SettingsSearchEntry(
    'help-notices',
    _help,
    'settings.search.about',
    'settings.aboutLegal',
    ['关于应用', '關於應用', 'About', '说明与声明', '說明與聲明', 'legal', 'notices'],
  ),
  SettingsSearchEntry(
    'first-use-setup',
    _help,
    'settings.search.firstUse',
    'settings.aboutLegal',
    ['首次使用设置', '首次使用設定', 'first use setup', 'onboarding'],
  ),
];

final _languages = [
  for (final locale in AppStrings.supportedLocales) AppStrings.resolve(locale),
];

/// Every locale participates in matching; only [strings] supplies display copy.
/// Stable ties retain index order. No user data participates in ranking.
List<SettingsSearchHit> searchSettings(String query, AppStrings strings) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  final ranked = <(int, int, SettingsSearchEntry)>[];
  for (final (position, entry) in settingsSearchIndex.indexed) {
    var rank = 3;
    for (final language in _languages) {
      final title = language.text(entry.titleKey).toLowerCase();
      if (title.startsWith(needle)) {
        rank = 0;
      } else if (rank > 1 && title.contains(needle)) {
        rank = 1;
      }
      if (rank > 2 &&
          [
            entry.groupKey,
            entry.section.labelKey,
          ].any((key) => language.text(key).toLowerCase().contains(needle))) {
        rank = 2;
      }
    }
    if (rank > 2 &&
        entry.aliases.any((alias) => alias.toLowerCase().contains(needle))) {
      rank = 2;
    }
    if (rank < 3) ranked.add((rank, position, entry));
  }
  ranked.sort(
    (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
  );
  return [
    for (final (_, _, entry) in ranked.take(20))
      SettingsSearchHit(
        title: strings.text(entry.titleKey),
        path: _path(
          strings.text(entry.section.labelKey),
          strings.text(entry.groupKey),
        ),
        section: entry.section,
        rowId: entry.rowId,
      ),
  ];
}

// A section entry's group is the section itself: show "个性化", not
// "个性化 › 个性化".
String _path(String section, String group) =>
    group == section ? section : '$section › $group';

// Same rule as the help page: the entry exists only while this device still
// needs first-use setup, so search does not offer it otherwise.
bool _firstUseShown(BuildContext context) =>
    FirstUseSetupEntry.of(context) != null &&
    FirstUseSetupEntry.manualAvailabilityOf(context)?.value == true;

Widget buildSettingsSearchResults(
  BuildContext context,
  String query,
  void Function(SettingsSection section, String? rowId) open,
) => SettingsSearchResults(
  query: query,
  hits: [
    for (final hit in searchSettings(query, AppStrings.of(context)))
      if (hit.rowId != 'first-use-setup' || _firstUseShown(context)) hit,
  ],
  onOpen: (hit) => open(hit.section, hit.rowId),
);

import '../../design_system/icons/icon_semantic.dart';

// Settings v2 (0.7.4.2): 常规与数据 split into 常规, 个性化, 数据与记录.
const visibleSettingsSections = <SettingsSection>[
  SettingsSection.accountIdentity,
  SettingsSection.generalData,
  SettingsSection.gameTelemetry,
  SettingsSection.personalization,
  SettingsSection.syncPrivacy,
  SettingsSection.notifications,
  SettingsSection.dataRecords,
  SettingsSection.screenReading,
  SettingsSection.diagnostics,
  SettingsSection.aboutLegal,
];

enum SettingsSection {
  accountIdentity(
    labelKey: 'settings.accountIdentity',
    descriptionKey: 'settings.accountIdentity.description',
    icon: StarBridgeIconSemantic.account,
  ),
  generalData(
    labelKey: 'settings.generalData',
    descriptionKey: 'settings.generalData.description',
    icon: StarBridgeIconSemantic.generalData,
  ),
  // D1484: game telemetry has its own entry near the top (recommended, read only, this PC only).
  gameTelemetry(
    labelKey: 'settings.gameTelemetry',
    descriptionKey: 'settings.gameTelemetry.description',
    icon: StarBridgeIconSemantic.connected,
  ),
  personalization(
    labelKey: 'settings.personalization',
    descriptionKey: 'settings.personalization.description',
    icon: StarBridgeIconSemantic.scene,
  ),
  dataRecords(
    labelKey: 'settings.dataRecords',
    descriptionKey: 'settings.dataRecords.description',
    icon: StarBridgeIconSemantic.cache,
  ),
  // 屏幕读取（本机设置）：读取游戏画面的功能，每项单独开关，默认关。
  screenReading(
    labelKey: 'settings.screenReading',
    descriptionKey: 'settings.screenReading.description',
    icon: StarBridgeIconSemantic.statusGame,
  ),
  syncPrivacy(
    labelKey: 'settings.syncPrivacy',
    descriptionKey: 'settings.syncPrivacy.description',
    icon: StarBridgeIconSemantic.privacy,
  ),
  notifications(
    labelKey: 'settings.notifications',
    descriptionKey: 'settings.notifications.description',
    icon: StarBridgeIconSemantic.reminder,
  ),
  diagnostics(
    labelKey: 'settings.diagnostics',
    descriptionKey: 'settings.diagnostics.description',
    icon: StarBridgeIconSemantic.diagnostics,
  ),
  aboutLegal(
    labelKey: 'settings.aboutLegal',
    descriptionKey: 'settings.aboutLegal.description',
    icon: StarBridgeIconSemantic.legalNotice,
  );

  const SettingsSection({
    required this.labelKey,
    required this.descriptionKey,
    required this.icon,
  });

  final String labelKey;
  final String descriptionKey;
  final StarBridgeIconSemantic icon;
}

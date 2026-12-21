import 'package:flutter/foundation.dart';

import 'notification_organization_options.dart';
import 'player_activity_targets.dart';

export 'player_activity_targets.dart';

enum NotificationSettingsAvailability {
  loading,
  signedOut,
  unavailable,
  available,
}

enum NotificationSettingsOperation { none, saving }

enum NotificationSettingsFailure {
  hostUnavailable,
  readFailed,
  writeFailed,
  writeConflict,
  rallyHotkeyInvalid,
  rallyHotkeyReserved,
  rallyHotkeyDuplicate,
  rallyHotkeyMenu,
  rallyHotkeyInformation,
  invalidResponse,
}

enum NotificationSettingsWriteOutcome { completed, failed }

enum DesktopNotificationPosition { topLeft, bottomLeft, topRight, bottomRight }

enum NotificationSoundAvailability { notImplemented, unavailable, available }

enum NotificationPreviewMode { fullContent, sourceOnly, hiddenDetails }

enum NotificationSourceKind {
  officialFleet,
  community,
  room,
  operation,
  friends,
  directMessages,
}

enum NotificationSourceMode { normal, importantOnly, doNotDisturb }

@immutable
final class NotificationSoundSettings {
  const NotificationSoundSettings({
    required this.availability,
    required this.enabled,
  });

  const NotificationSoundSettings.notImplemented()
    : availability = NotificationSoundAvailability.notImplemented,
      enabled = false;

  final NotificationSoundAvailability availability;
  final bool enabled;

  NotificationSoundSettings copyWith({bool? enabled}) =>
      NotificationSoundSettings(
        availability: availability,
        enabled: enabled ?? this.enabled,
      );
}

@immutable
final class NotificationChannelSettings {
  const NotificationChannelSettings({
    this.inAppEnabled = true,
    required this.windowsDesktopEnabled,
    required this.directMessageWindowsEnabled,
    required this.overlayEnabled,
    required this.desktopPosition,
    required this.sound,
    this.rallyAlertsEnabled = true,
    this.tradeWindowsEnabled = true,
    this.eventRemindersEnabled = true,
    this.achievementCard = true,
    this.achievementSound = true,
    this.achievementPosition = DesktopNotificationPosition.bottomRight,
  });

  factory NotificationChannelSettings.newDevice() =>
      const NotificationChannelSettings(
        windowsDesktopEnabled: true,
        directMessageWindowsEnabled: false,
        overlayEnabled: true,
        desktopPosition: DesktopNotificationPosition.bottomRight,
        sound: NotificationSoundSettings.notImplemented(),
      );

  final bool windowsDesktopEnabled;
  final bool inAppEnabled;
  final bool directMessageWindowsEnabled;
  final bool overlayEnabled;
  final DesktopNotificationPosition desktopPosition;
  final NotificationSoundSettings sound;
  // Main-fleet rally alerts (banner, sound, Windows, taskbar) have their own
  // switch, independent of the overlay channel and the notice module.
  final bool rallyAlertsEnabled;
  // 交易提醒 (user 10-28): under the Windows switch, on by default.
  final bool tradeWindowsEnabled;
  final bool eventRemindersEnabled;
  final bool achievementCard;
  // Retain this preference while the card is disabled.
  final bool achievementSound;
  final DesktopNotificationPosition achievementPosition;

  NotificationChannelSettings copyWith({
    bool? inAppEnabled,
    bool? windowsDesktopEnabled,
    bool? directMessageWindowsEnabled,
    bool? overlayEnabled,
    DesktopNotificationPosition? desktopPosition,
    NotificationSoundSettings? sound,
    bool? rallyAlertsEnabled,
    bool? tradeWindowsEnabled,
    bool? eventRemindersEnabled,
    bool? achievementCard,
    bool? achievementSound,
    DesktopNotificationPosition? achievementPosition,
  }) => NotificationChannelSettings(
    inAppEnabled: inAppEnabled ?? this.inAppEnabled,
    windowsDesktopEnabled: windowsDesktopEnabled ?? this.windowsDesktopEnabled,
    directMessageWindowsEnabled:
        directMessageWindowsEnabled ?? this.directMessageWindowsEnabled,
    overlayEnabled: overlayEnabled ?? this.overlayEnabled,
    desktopPosition: desktopPosition ?? this.desktopPosition,
    sound: sound ?? this.sound,
    rallyAlertsEnabled: rallyAlertsEnabled ?? this.rallyAlertsEnabled,
    tradeWindowsEnabled: tradeWindowsEnabled ?? this.tradeWindowsEnabled,
    eventRemindersEnabled: eventRemindersEnabled ?? this.eventRemindersEnabled,
    achievementCard: achievementCard ?? this.achievementCard,
    achievementSound: achievementSound ?? this.achievementSound,
    achievementPosition: achievementPosition ?? this.achievementPosition,
  );

  Object get _key => (
    inAppEnabled,
    windowsDesktopEnabled,
    directMessageWindowsEnabled,
    overlayEnabled,
    desktopPosition,
    sound.availability,
    sound.enabled,
    rallyAlertsEnabled,
    tradeWindowsEnabled,
    eventRemindersEnabled,
    achievementCard,
    achievementSound,
    achievementPosition,
  );

  @override
  bool operator ==(Object other) =>
      other is NotificationChannelSettings && _key == other._key;

  @override
  int get hashCode => _key.hashCode;
}

@immutable
final class NotificationSourceRule {
  const NotificationSourceRule({
    required this.sourceRef,
    required this.kind,
    required this.displayName,
    required this.contextLabel,
    required this.mode,
    this.logoImageData,
    this.organizationCode,
    this.organizationOptions = const NotificationOrganizationOptions(),
  });

  /// A community's code, for finding its rule from its own page.
  final String? organizationCode;
  final NotificationOrganizationOptions organizationOptions;
  final String sourceRef;
  final NotificationSourceKind kind;
  final String displayName;
  final String contextLabel;
  final NotificationSourceMode mode;
  final String? logoImageData;

  NotificationSourceRule copyWith({
    NotificationSourceMode? mode,
    String? organizationCode,
    NotificationOrganizationOptions? organizationOptions,
  }) => NotificationSourceRule(
    organizationCode: organizationCode ?? this.organizationCode,
    organizationOptions: organizationOptions ?? this.organizationOptions,
    sourceRef: sourceRef,
    kind: kind,
    displayName: displayName,
    contextLabel: contextLabel,
    mode: mode ?? this.mode,
    logoImageData: logoImageData,
  );
}

@immutable
final class PlayerActivityNotificationSettings {
  const PlayerActivityNotificationSettings({
    required this.enabled,
    required this.includeOrganization,
    this.includeOfficialFleet,
    required this.includeFriends,
    required this.includeCurrentRoom,
    required this.notifyOnline,
    required this.notifyOffline,
    required this.notifyGameStarted,
    required this.notifyGameStopped,
    required this.backgroundOnly,
    required this.reduceInGame,
    this.targetRules,
    this.directory = const ActivityDirectory(),
  });

  factory PlayerActivityNotificationSettings.migratedDefault() =>
      const PlayerActivityNotificationSettings(
        enabled: false,
        includeOrganization: true,
        includeFriends: false,
        includeCurrentRoom: false,
        notifyOnline: true,
        notifyOffline: false,
        notifyGameStarted: true,
        notifyGameStopped: false,
        backgroundOnly: true,
        reduceInGame: true,
      );

  final bool enabled;
  final bool includeOrganization;
  final bool? includeOfficialFleet;
  final bool includeFriends;
  final bool includeCurrentRoom;
  final bool notifyOnline;
  final bool notifyOffline;
  final bool notifyGameStarted;
  final bool notifyGameStopped;
  final bool backgroundOnly;
  final bool reduceInGame;
  final List<ActivityTargetRule>? targetRules;
  final ActivityDirectory directory;

  Set<ActivityEvent> get legacyEvents => Set.unmodifiable({
    if (notifyOnline) ActivityEvent.online,
    if (notifyOffline) ActivityEvent.offline,
    if (notifyGameStarted) ActivityEvent.startedGame,
    if (notifyGameStopped) ActivityEvent.stoppedGame,
  });

  List<ActivityTargetRule> get rows {
    ActivityTargetRule row(ActivityTargetKind kind, bool on) =>
        ActivityTargetRule(kind, enabled: on, events: legacyEvents);
    return targetRules ??
        [
          row(ActivityTargetKind.allFriends, includeFriends),
          row(ActivityTargetKind.allOrganizations, includeOrganization),
          if (includeOfficialFleet case final fleet?)
            row(ActivityTargetKind.officialFleet, fleet),
          if (includeCurrentRoom) row(ActivityTargetKind.currentRoom, true),
        ];
  }

  PlayerActivityNotificationSettings withRows(List<ActivityTargetRule> next) {
    bool on(ActivityTargetKind kind) =>
        next.any((r) => r.kind == kind && r.enabled);
    // Legacy events stay global. Individual overrides cannot broaden a legacy audience.
    return copyWith(
      targetRules: List.unmodifiable(next),
      includeFriends: on(ActivityTargetKind.allFriends),
      includeOrganization: on(ActivityTargetKind.allOrganizations),
      includeOfficialFleet: includeOfficialFleet == null
          ? null
          : on(ActivityTargetKind.officialFleet),
      includeCurrentRoom: on(ActivityTargetKind.currentRoom),
    );
  }

  int get audienceCount => [
    includeOrganization,
    includeOfficialFleet == true,
    includeFriends,
    includeCurrentRoom,
  ].where((value) => value).length;

  int get eventCount => [
    notifyOnline,
    notifyOffline,
    notifyGameStarted,
    notifyGameStopped,
  ].where((value) => value).length;

  PlayerActivityNotificationSettings copyWith({
    bool? enabled,
    bool? includeOrganization,
    bool? includeOfficialFleet,
    bool? includeFriends,
    bool? includeCurrentRoom,
    bool? notifyOnline,
    bool? notifyOffline,
    bool? notifyGameStarted,
    bool? notifyGameStopped,
    bool? backgroundOnly,
    bool? reduceInGame,
    List<ActivityTargetRule>? targetRules,
  }) => PlayerActivityNotificationSettings(
    enabled: enabled ?? this.enabled,
    includeOrganization: includeOrganization ?? this.includeOrganization,
    includeOfficialFleet: includeOfficialFleet ?? this.includeOfficialFleet,
    includeFriends: includeFriends ?? this.includeFriends,
    includeCurrentRoom: includeCurrentRoom ?? this.includeCurrentRoom,
    notifyOnline: notifyOnline ?? this.notifyOnline,
    notifyOffline: notifyOffline ?? this.notifyOffline,
    notifyGameStarted: notifyGameStarted ?? this.notifyGameStarted,
    notifyGameStopped: notifyGameStopped ?? this.notifyGameStopped,
    backgroundOnly: backgroundOnly ?? this.backgroundOnly,
    reduceInGame: reduceInGame ?? this.reduceInGame,
    targetRules: targetRules ?? this.targetRules,
    directory: directory,
  );
}

@immutable
final class ContinuousPlayReminderSettings {
  const ContinuousPlayReminderSettings({
    required this.enabled,
    required this.firstReminderMinutes,
    required this.repeatReminderMinutes,
  });

  factory ContinuousPlayReminderSettings.migratedDefault() =>
      const ContinuousPlayReminderSettings(
        enabled: true,
        firstReminderMinutes: 120,
        repeatReminderMinutes: 120,
      );

  static const supportedFirstReminderMinutes = <int>[60, 90, 120, 180];
  static const supportedRepeatReminderMinutes = <int>[60, 120];

  final bool enabled;
  final int firstReminderMinutes;
  final int repeatReminderMinutes;

  ContinuousPlayReminderSettings copyWith({
    bool? enabled,
    int? firstReminderMinutes,
    int? repeatReminderMinutes,
  }) => ContinuousPlayReminderSettings(
    enabled: enabled ?? this.enabled,
    firstReminderMinutes: firstReminderMinutes ?? this.firstReminderMinutes,
    repeatReminderMinutes: repeatReminderMinutes ?? this.repeatReminderMinutes,
  );
}

typedef RallyHotkeys = ({String accept, String decline});

const RallyHotkeys defaultRallyHotkeys = (accept: 'Alt+8', decline: 'Alt+0');

/// What a rally uses now (R1 11-23): the saved pair, the backup pair when the saved
/// one collides with the information or menu key ([conflict]), or no pair at all.
typedef RallyHotkeysInUse = ({
  String accept,
  String decline,
  String state,
  String? conflict,
});

@immutable
final class NotificationSettingsValue {
  NotificationSettingsValue({
    this.localInAppOnly = false,
    this.desktopDeliveryAvailable = false,
    this.directMessageDeliveryAvailable = false,
    this.overlayDeliveryAvailable = false,
    this.rallyAlertsAvailable = false,
    this.rallyHotkeys,
    this.rallyHotkeysInUse,
    this.tradeDeliveryAvailable = false,
    this.achievementRemindersAvailable = true,
    required this.channels,
    required List<NotificationSourceRule> sourceRules,
    required this.previewMode,
    required this.playerActivity,
    required this.continuousPlay,
  }) : sourceRules = List.unmodifiable(sourceRules);

  factory NotificationSettingsValue.reviewDefaults({
    required List<NotificationSourceRule> sourceRules,
  }) => NotificationSettingsValue(
    channels: NotificationChannelSettings.newDevice(),
    sourceRules: sourceRules,
    previewMode: NotificationPreviewMode.sourceOnly,
    playerActivity: PlayerActivityNotificationSettings.migratedDefault(),
    continuousPlay: ContinuousPlayReminderSettings.migratedDefault(),
  );

  final NotificationChannelSettings channels;
  final bool localInAppOnly;
  final bool desktopDeliveryAvailable;
  final bool directMessageDeliveryAvailable;
  final bool overlayDeliveryAvailable;
  final bool rallyAlertsAvailable;
  final RallyHotkeys? rallyHotkeys;
  final RallyHotkeysInUse? rallyHotkeysInUse;
  final bool tradeDeliveryAvailable;
  final bool achievementRemindersAvailable;
  final List<NotificationSourceRule> sourceRules;
  final NotificationPreviewMode previewMode;
  final PlayerActivityNotificationSettings playerActivity;
  final ContinuousPlayReminderSettings continuousPlay;

  NotificationSettingsValue copyWith({
    NotificationChannelSettings? channels,
    RallyHotkeys? rallyHotkeys,
    List<NotificationSourceRule>? sourceRules,
    NotificationPreviewMode? previewMode,
    PlayerActivityNotificationSettings? playerActivity,
    ContinuousPlayReminderSettings? continuousPlay,
  }) => NotificationSettingsValue(
    localInAppOnly: localInAppOnly,
    desktopDeliveryAvailable: desktopDeliveryAvailable,
    directMessageDeliveryAvailable: directMessageDeliveryAvailable,
    overlayDeliveryAvailable: overlayDeliveryAvailable,
    rallyAlertsAvailable: rallyAlertsAvailable,
    rallyHotkeys: rallyHotkeys ?? this.rallyHotkeys,
    rallyHotkeysInUse: rallyHotkeys == null ? rallyHotkeysInUse : null,
    tradeDeliveryAvailable: tradeDeliveryAvailable,
    achievementRemindersAvailable: achievementRemindersAvailable,
    channels: channels ?? this.channels,
    sourceRules: sourceRules ?? this.sourceRules,
    previewMode: previewMode ?? this.previewMode,
    playerActivity: playerActivity ?? this.playerActivity,
    continuousPlay: continuousPlay ?? this.continuousPlay,
  );

  NotificationSettingsValue updateSourceMode(
    String sourceRef,
    NotificationSourceMode mode,
  ) => copyWith(
    sourceRules: [
      for (final rule in sourceRules)
        if (rule.sourceRef == sourceRef) rule.copyWith(mode: mode) else rule,
    ],
  );
}

@immutable
final class NotificationSettingsSnapshot {
  const NotificationSettingsSnapshot.signedOut()
    : availability = NotificationSettingsAvailability.signedOut,
      settings = null,
      revision = null,
      allowEditing = false,
      failure = null;

  const NotificationSettingsSnapshot.unavailable({
    this.failure = NotificationSettingsFailure.hostUnavailable,
  }) : availability = NotificationSettingsAvailability.unavailable,
       settings = null,
       revision = null,
       allowEditing = false;

  const NotificationSettingsSnapshot.available({
    required this.settings,
    required this.revision,
    this.allowEditing = true,
  }) : availability = NotificationSettingsAvailability.available,
       failure = null;

  final NotificationSettingsAvailability availability;
  final NotificationSettingsValue? settings;
  final int? revision;
  final bool allowEditing;
  final NotificationSettingsFailure? failure;
}

@immutable
final class NotificationSettingsWriteResult {
  const NotificationSettingsWriteResult.completed(this.snapshot)
    : outcome = NotificationSettingsWriteOutcome.completed,
      failure = null;

  const NotificationSettingsWriteResult.failed(this.failure)
    : outcome = NotificationSettingsWriteOutcome.failed,
      snapshot = null;

  final NotificationSettingsWriteOutcome outcome;
  final NotificationSettingsSnapshot? snapshot;
  final NotificationSettingsFailure? failure;
}

@immutable
final class NotificationSettingsProjection {
  const NotificationSettingsProjection.loading()
    : availability = NotificationSettingsAvailability.loading,
      settings = null,
      revision = null,
      allowEditing = false,
      operation = NotificationSettingsOperation.none,
      failure = null;

  const NotificationSettingsProjection._({
    required this.availability,
    required this.settings,
    required this.revision,
    required this.allowEditing,
    required this.operation,
    required this.failure,
  });

  factory NotificationSettingsProjection.fromSnapshot(
    NotificationSettingsSnapshot snapshot,
  ) => NotificationSettingsProjection._(
    availability: snapshot.availability,
    settings: snapshot.settings,
    revision: snapshot.revision,
    allowEditing: snapshot.allowEditing,
    operation: NotificationSettingsOperation.none,
    failure: snapshot.failure,
  );

  final NotificationSettingsAvailability availability;
  final NotificationSettingsValue? settings;
  final int? revision;
  final bool allowEditing;
  final NotificationSettingsOperation operation;
  final NotificationSettingsFailure? failure;

  bool get canEdit =>
      availability == NotificationSettingsAvailability.available &&
      allowEditing &&
      operation == NotificationSettingsOperation.none;

  NotificationSettingsProjection copyWith({
    NotificationSettingsOperation? operation,
    NotificationSettingsFailure? failure,
    bool clearFailure = false,
  }) => NotificationSettingsProjection._(
    availability: availability,
    settings: settings,
    revision: revision,
    allowEditing: allowEditing,
    operation: operation ?? this.operation,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

import 'dart:async';

import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'notification_settings_models.dart';
import 'notification_settings_port.dart';
import 'bridge_notification_sources.dart';

final class LocalRoomReminder {
  const LocalRoomReminder(
    this.revision,
    this.invitations,
    this.applications, {
    this.desktopEligible = false,
    this.overlayHandled = false,
    this.overlayOutcome = 'notShown',
    this.desktopTicket,
    this.reminderId,
    this.kind = 'room',
    this.conversationKeys = const [],
    this.senderName,
    this.messagePreview,
    this.groupInvitations = 0,
  });
  final int revision, invitations, applications;

  /// D389: SCM Core group invitations, apart from room invitations.
  final int groupInvitations;
  final bool desktopEligible;
  final bool overlayHandled;
  final String overlayOutcome;
  final String? desktopTicket;
  final String? reminderId;
  final String kind;
  final List<String> conversationKeys;
  final String? senderName, messagePreview;
}

final class BridgeNotificationSettingsAdapter
    implements NotificationSettingsPort {
  BridgeNotificationSettingsAdapter(this.session) {
    notificationSourceDeliveryEpoch(session).addListener(_clearSourceReminder);
    var schedules = session.hostCapabilities.contains(activityEventsCapability);
    _capabilities = session.capabilitiesChanged.listen((_) {
      final next = session.hostCapabilities.contains(activityEventsCapability);
      if (schedules == next) return;
      schedules = next;
      _invalidations.add(null);
    });
    _subscription = session.events.listen((event) {
      if (event.name == 'notificationSettings.social') {
        final data = event.payload;
        final count = data['count'],
            revision = data['revision'],
            kind = data['kind'];
        if (data['schemaVersion'] == 1 &&
            count is int &&
            count > 0 &&
            count <= 5000 &&
            revision is int &&
            revision >= 0 &&
            (kind == 'direct' || kind == 'friend')) {
          final rawKeys = data['conversationKeys'];
          final keys =
              rawKeys is List &&
                  rawKeys.length <= 2000 &&
                  rawKeys.every(
                    (k) =>
                        k is String && RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(k),
                  )
              ? rawKeys.cast<String>()
              : <String>[];
          final rawSender = data['senderName'],
              rawPreview = data['messagePreview'];
          final sender =
              rawSender is String &&
                  rawSender.length <= 512 &&
                  !rawSender.runes.any((code) => code < 32 || code == 127)
              ? rawSender
              : null;
          final preview = rawPreview is String && rawPreview.length <= 4096
              ? rawPreview.replaceAll(RegExp(r'\s+'), ' ').trim()
              : null;
          _reminders.add(
            LocalRoomReminder(
              revision,
              count,
              0,
              kind: kind as String,
              conversationKeys: List.unmodifiable(keys),
              senderName: kind == 'direct' && count == 1 ? sender : null,
              messagePreview: kind == 'direct' && count == 1 ? preview : null,
            ),
          );
        }
      }
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _reminders.add(null);
        _invalidations.add(null);
      }
    });
  }
  final BridgeClientSession session;
  final _reminders = StreamController<LocalRoomReminder?>.broadcast(sync: true);
  final _invalidations = StreamController<void>.broadcast();
  late final StreamSubscription<Object?> _subscription;
  late final StreamSubscription<void> _capabilities;
  Stream<LocalRoomReminder?> get reminders => _reminders.stream;
  void _clearSourceReminder() {
    if (!_reminders.isClosed) _reminders.add(null);
  }

  void onRoomReminder(Object? raw) {
    if (_reminders.isClosed || raw is! Map || raw['schemaVersion'] != 1) return;
    final revision = raw['revision'],
        invitations = raw['invitations'],
        applications = raw['applications'],
        groups = raw['groupInvitations'] ?? 0;
    if (revision is! int ||
        revision < 0 ||
        invitations is! int ||
        applications is! int ||
        groups is! int ||
        invitations < 0 ||
        applications < 0 ||
        groups < 0 ||
        invitations + applications + groups <= 0 ||
        invitations + applications + groups > 512) {
      return;
    }
    if (raw.containsKey('desktopEligible') && raw['desktopEligible'] is! bool) {
      return;
    }
    if (raw.containsKey('overlayHandled') && raw['overlayHandled'] is! bool) {
      return;
    }
    final overlayHandled = raw['overlayHandled'] == true;
    final overlayOutcome = switch (raw['overlayOutcome']) {
      'shown' => 'shown',
      'notShown' => 'notShown',
      'unknown' => 'unknown',
      null when !raw.containsKey('overlayOutcome') =>
        overlayHandled ? 'shown' : 'notShown',
      _ => 'unknown',
    };
    final ticket = raw['desktopTicket'];
    if (ticket != null &&
        (ticket is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(ticket))) {
      return;
    }
    final rawReminderId = raw['reminderId'];
    final reminderId =
        rawReminderId is String &&
            RegExp(r'^[a-f0-9]{32}$').hasMatch(rawReminderId)
        ? rawReminderId
        : null;
    _reminders.add(
      LocalRoomReminder(
        revision,
        invitations,
        applications,
        desktopEligible: raw['desktopEligible'] == true,
        overlayHandled: overlayHandled,
        overlayOutcome: overlayOutcome,
        desktopTicket: ticket as String?,
        reminderId: reminderId,
        groupInvitations: groups,
      ),
    );
  }

  @override
  Stream<void> get invalidations => _invalidations.stream;
  NotificationSettingsFailure _failure(
    Object error,
    bool write,
  ) => switch (error) {
    BridgeClientException(code: 'notificationSettings.write_conflict') =>
      NotificationSettingsFailure.writeConflict,
    BridgeClientException(
      code: 'host.capability_missing' || 'bridge.disconnected',
    ) =>
      NotificationSettingsFailure.hostUnavailable,
    BridgeClientException(code: 'notificationSettings.rally_hotkey_invalid') =>
      NotificationSettingsFailure.rallyHotkeyInvalid,
    BridgeClientException(code: 'notificationSettings.rally_hotkey_reserved') =>
      NotificationSettingsFailure.rallyHotkeyReserved,
    BridgeClientException(
      code: 'notificationSettings.rally_hotkey_duplicate',
    ) =>
      NotificationSettingsFailure.rallyHotkeyDuplicate,
    BridgeClientException(code: 'notificationSettings.rally_hotkey_menu') =>
      NotificationSettingsFailure.rallyHotkeyMenu,
    BridgeClientException(
      code: 'notificationSettings.rally_hotkey_information',
    ) =>
      NotificationSettingsFailure.rallyHotkeyInformation,
    FormatException() => NotificationSettingsFailure.invalidResponse,
    _ =>
      write
          ? NotificationSettingsFailure.writeFailed
          : NotificationSettingsFailure.readFailed,
  };
  Future<NotificationSettingsSnapshot> _call(
    String name, [
    Map<String, Object?> fields = const {},
  ]) async {
    if (!session.hostCapabilities.contains('notificationSettings.$name')) {
      return const NotificationSettingsSnapshot.unavailable();
    }
    final response = await session.request(
      'notificationSettings.$name',
      payload: {'schemaVersion': 1, ...fields},
    );
    final data = response.payload;
    final revision = data['revision'], enabled = data['inAppEnabled'];
    final accept = data['rallyAcceptBinding'],
        decline = data['rallyDeclineBinding'];
    final inUse = _rallyHotkeysInUse(data['rallyHotkeysInUse']);
    if ((accept != null || decline != null) &&
        (accept is! String || decline is! String)) {
      throw const FormatException();
    }
    if (data['schemaVersion'] != 1 ||
        revision is! int ||
        revision < 0 ||
        enabled is! bool ||
        (data.containsKey('windowsEnabled') &&
            data['windowsEnabled'] is! bool) ||
        (data.containsKey('directMessageWindowsEnabled') &&
            data['directMessageWindowsEnabled'] is! bool) ||
        (data.containsKey('overlayEnabled') &&
            data['overlayEnabled'] is! bool) ||
        (data.containsKey('rallyAlerts') && data['rallyAlerts'] is! bool) ||
        (data.containsKey('eventRemindersEnabled') &&
            data['eventRemindersEnabled'] is! bool) ||
        (data.containsKey('achievementCard') &&
            data['achievementCard'] is! bool) ||
        (data.containsKey('achievementSound') &&
            data['achievementSound'] is! bool) ||
        (data.containsKey('tradeWindowsEnabled') &&
            data['tradeWindowsEnabled'] is! bool)) {
      throw const FormatException();
    }
    final positions = DesktopNotificationPosition.values.where(
      (v) => v.name == data['position'],
    );
    final achievementPosition = data.containsKey('achievementPosition')
        ? DesktopNotificationPosition.values
              .where((v) => v.name == data['achievementPosition'])
              .firstOrNull
        : DesktopNotificationPosition.bottomRight;
    final previews = NotificationPreviewMode.values.where(
      (v) => v.name == data['preview'],
    );
    if (positions.length != 1 ||
        achievementPosition == null ||
        previews.length != 1) {
      throw const FormatException();
    }
    return NotificationSettingsSnapshot.available(
      revision: revision,
      settings: NotificationSettingsValue(
        localInAppOnly: true,
        desktopDeliveryAvailable: data.containsKey('windowsEnabled'),
        directMessageDeliveryAvailable: data.containsKey(
          'directMessageWindowsEnabled',
        ),
        overlayDeliveryAvailable: data.containsKey('overlayEnabled'),
        rallyAlertsAvailable: data.containsKey('rallyAlerts'),
        rallyHotkeys: accept is String && decline is String
            ? (accept: accept, decline: decline)
            : null,
        rallyHotkeysInUse: inUse,
        tradeDeliveryAvailable: data.containsKey('tradeWindowsEnabled'),
        achievementRemindersAvailable:
            data.containsKey('achievementCard') ||
            data.containsKey('achievementSound') ||
            data.containsKey('achievementPosition'),
        channels: NotificationChannelSettings(
          inAppEnabled: enabled,
          windowsDesktopEnabled: data['windowsEnabled'] == true,
          directMessageWindowsEnabled:
              data['directMessageWindowsEnabled'] == true,
          overlayEnabled: data['overlayEnabled'] == true,
          desktopPosition: positions.single,
          sound: const NotificationSoundSettings.notImplemented(),
          rallyAlertsEnabled: data['rallyAlerts'] != false,
          // Missing means an older Host: the Host default (on) applies.
          tradeWindowsEnabled: data['tradeWindowsEnabled'] != false,
          eventRemindersEnabled: data['eventRemindersEnabled'] != false,
          achievementCard: data['achievementCard'] != false,
          achievementSound: data['achievementSound'] != false,
          achievementPosition: achievementPosition,
        ),
        sourceRules: const [],
        previewMode: previews.single,
        playerActivity: PlayerActivityNotificationSettings.migratedDefault(),
        continuousPlay: ContinuousPlayReminderSettings.migratedDefault()
            .copyWith(enabled: false),
      ),
    );
  }

  @override
  Future<NotificationSettingsSnapshot> read() async {
    try {
      return await _call('read');
    } catch (e) {
      return NotificationSettingsSnapshot.unavailable(
        failure: _failure(e, false),
      );
    }
  }

  @override
  Future<NotificationSettingsWriteResult> update(
    NotificationSettingsValue value, {
    required int expectedRevision,
  }) async {
    try {
      final result = await _call('save', {
        'expectedRevision': expectedRevision,
        'inAppEnabled': value.channels.inAppEnabled,
        'position': value.channels.desktopPosition.name,
        if (value.achievementRemindersAvailable) ...{
          'achievementCard': value.channels.achievementCard,
          'achievementSound': value.channels.achievementSound,
          'achievementPosition': value.channels.achievementPosition.name,
        },
        'preview': value.previewMode.name,
        if (value.desktopDeliveryAvailable)
          'windowsEnabled': value.channels.windowsDesktopEnabled,
        if (value.overlayDeliveryAvailable)
          'overlayEnabled': value.channels.overlayEnabled,
        if (ActivityProtocol.of(session).eventsForwarded)
          'eventRemindersEnabled': value.channels.eventRemindersEnabled,
        if (value.rallyAlertsAvailable)
          'rallyAlerts': value.channels.rallyAlertsEnabled,
        if (value.rallyHotkeys case final rally?) ...{
          'rallyAcceptBinding': rally.accept,
          'rallyDeclineBinding': rally.decline,
        },
        if (value.directMessageDeliveryAvailable)
          'directMessageWindowsEnabled':
              value.channels.directMessageWindowsEnabled,
        if (value.tradeDeliveryAvailable)
          'tradeWindowsEnabled': value.channels.tradeWindowsEnabled,
      });
      if (result.availability != NotificationSettingsAvailability.available) {
        return const NotificationSettingsWriteResult.failed(
          NotificationSettingsFailure.hostUnavailable,
        );
      }
      return NotificationSettingsWriteResult.completed(result);
    } catch (e) {
      return NotificationSettingsWriteResult.failed(_failure(e, true));
    }
  }

  @override
  Future<void> close() async {
    notificationSourceDeliveryEpoch(session)
        .removeListener(_clearSourceReminder);
    await _subscription.cancel();
    await _capabilities.cancel();
    await _reminders.close();
    await _invalidations.close();
  }
}

/// The rally keys in use, as the Host resolved them; an older Host sends none.
RallyHotkeysInUse? _rallyHotkeysInUse(Object? value) {
  if (value == null) return null;
  if (value is! Map) throw const FormatException();
  final accept = value['accept'], decline = value['decline'];
  final state = value['state'], conflict = value['conflict'];
  if (accept is! String ||
      decline is! String ||
      state is! String ||
      !const {'saved', 'backup', 'unavailable'}.contains(state) ||
      (conflict != null && conflict is! String)) {
    throw const FormatException();
  }
  return (
    accept: accept,
    decline: decline,
    state: state,
    conflict: conflict as String?,
  );
}

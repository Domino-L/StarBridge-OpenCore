import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/icons/icon_semantic.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../tools/key_bindings_port.dart';
import 'achievement_reminder_section.dart';
import 'notification_settings_activity.dart';
import 'notification_settings_channels.dart';
import 'notification_settings_common.dart';
import 'notification_settings_models.dart';
import 'notification_settings_module.dart';
import 'notification_settings_play_reminders.dart';
import 'notification_source_browser.dart';
import '../../app/global_quiet/global_quiet_ui.dart';
import 'global_quiet_settings_section.dart';
import 'notification_audio_controller.dart';
import '../../app/preferences/chat_flash_preference.dart';
import 'chat_flash_setting_panel.dart';
import 'notification_audio_panel.dart';
import 'settings_capability_overview.dart';
import 'settings_models.dart';
import 'notification_save_queue.dart';
import 'notification_sources_connected_panel.dart';
import 'v2/settings_layout.dart';
import 'notification_connected_panels.dart';

import 'help_support_waiting.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../platform/host/desktop_notification_port.dart';

class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({
    required this.module,
    this.audio,
    this.desktop,
    this.session,
    this.chatFlash,
    super.key,
  });

  final NotificationSettingsModule module;
  final NotificationAudioController? audio;
  final DesktopNotificationPort? desktop;
  final BridgeClientSession? session;

  /// "来私信时任务栏闪烁" (ChatFlash074); the row shows only when given.
  final ChatFlashPreference? chatFlash;

  @override
  Widget build(BuildContext context) => NotificationSaveFrame(
    owner: module,
    session: session,
    child: _NotificationSettingsBody(
      module: module,
      audio: audio,
      desktop: desktop,
      session: session,
      chatFlash: chatFlash,
    ),
  );
}

class _NotificationSettingsBody extends StatefulWidget {
  const _NotificationSettingsBody({
    required this.module,
    this.audio,
    this.desktop,
    this.session,
    this.chatFlash,
  });
  final NotificationSettingsModule module;
  final NotificationAudioController? audio;
  final DesktopNotificationPort? desktop;
  final BridgeClientSession? session;
  final ChatFlashPreference? chatFlash;

  @override
  State<_NotificationSettingsBody> createState() =>
      _NotificationSettingsBodyState();
}

class _NotificationSettingsBodyState extends State<_NotificationSettingsBody> {
  // This slot belongs to the current Frame binding, never to the application.
  // Projection-only reads may move it, but must not retire an audio commit.
  final _audioPanelKey = GlobalKey(debugLabel: 'notification-audio-slot');
  bool _wasPending = false, _wasReading = false;
  int _phase = 0;
  InteractionSource _source = InteractionSource.programmatic;

  NotificationSettingsModule get module => widget.module;
  NotificationAudioController? get audio => widget.audio;
  DesktopNotificationPort? get desktop => widget.desktop;
  BridgeClientSession? get session => widget.session;

  // Observe the original owner's synchronous edge. This is provenance for
  // decoration only: no request, admission or result is owned here.
  void _observe() {
    final value = module.projection.value;
    final reading =
        value.availability == NotificationSettingsAvailability.loading;
    final pending =
        reading || value.operation == NotificationSettingsOperation.saving;
    if (pending && (!_wasPending || reading != _wasReading)) {
      _phase++;
      _source = captureStarBridgeActivationSource()();
    }
    _wasPending = pending;
    _wasReading = reading;
  }

  @override
  void initState() {
    super.initState();
    module.projection.addListener(_observe);
    _observe();
  }

  @override
  void didUpdateWidget(_NotificationSettingsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.module, module)) {
      oldWidget.module.projection.removeListener(_observe);
      module.projection.addListener(_observe);
      _wasPending = false;
      _source = InteractionSource.programmatic;
      _phase++;
      _observe();
    }
  }

  @override
  void dispose() {
    module.projection.removeListener(_observe);
    super.dispose();
  }

  bool _expanded = false;
  final _sourcesKey = GlobalKey();
  void _open(bool value) => setState(() => _expanded = value);

  @override
  Widget build(BuildContext context) {
    final queue = NotificationSaveScope.of(context)!;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('settings.notification.v2.$key');
    return ValueListenableBuilder<NotificationSettingsProjection>(
      valueListenable: module.projection,
      builder: (context, projection, _) {
        final saved = projection.settings;
        final failure = projection.failure ?? queue.failure;
        final settings = saved == null ? null : queue.project(saved);
        final connected =
            session != null && (settings == null || settings.localInAppOnly);
        final enabled =
            projection.allowEditing && (projection.canEdit || queue.busy);
        final state = switch (projection.availability) {
          NotificationSettingsAvailability.loading => NotificationLoadingView(
            key: ValueKey((module, _phase)),
            source: _source,
          ),
          NotificationSettingsAvailability.signedOut =>
            const NotificationStateView(
              key: Key('notification-settings-signed-out'),
              icon: StarBridgeIconSemantic.login,
              titleKey: 'settings.notification.signedOut.title',
              bodyKey: 'settings.notification.signedOut.body',
            ),
          NotificationSettingsAvailability.unavailable => NotificationStateView(
            key: const Key('notification-settings-unavailable'),
            icon: StarBridgeIconSemantic.warning,
            titleKey: 'settings.notification.unavailable.title',
            bodyKey: _failureKey(projection.failure),
            actionKey: 'settings.notification.retry',
            onAction: module.refresh,
            warning: true,
          ),

          NotificationSettingsAvailability.available => null,
        };
        if (state != null && audio == null && !connected) return state;
        Widget page(Widget? sources, Widget? activity, Widget? play) {
          final expanded = _expanded && sources != null;
          final main = SettingsPageLayout(
            key: const Key('notification-settings-content'),
            title: t('title'),
            description: t('intro'),
            children: [
              ?state,
              if (settings != null)
                NotificationChannelPanel(
                  desktop: desktop,
                  keyBindings:
                      session?.hostCapabilities.contains('keyBindings.read') ==
                          true
                      ? BridgeKeyBindings(session!)
                      : null,
                  onPreviewRally:
                      session?.hostCapabilities.contains(
                            'notificationSettings.previewRally',
                          ) ==
                          true
                      ? () => _previewRally(session!, desktop, strings)
                      : null,
                  showSound: audio == null,
                  settings: settings,
                  enabled: enabled,
                  onSave: module.save,
                ),
              if (audio != null)
                NotificationAudioPanel(key: _audioPanelKey, controller: audio!),
              if (!expanded && sources != null) sources,
              if (settings != null && settings.achievementRemindersAvailable)
                AchievementReminderSection(
                  settings: settings,
                  enabled: enabled,
                  onSave: module.save,
                ),
              ?activity,
              ?play,
              if (GlobalQuietUiScope.maybeOf(context) case final quiet?)
                GlobalQuietSettingsSection(source: quiet),
              if (settings != null &&
                  !settings.localInAppOnly &&
                  widget.chatFlash != null)
                ChatFlashSettingPanel(preference: widget.chatFlash!),
              if ((settings, session) case (final settings?, final host?))
                ListenableBuilder(
                  listenable: ActivityProtocol.of(host),
                  builder: (context, _) {
                    if (!ActivityProtocol.of(host).eventsForwarded) {
                      return const SizedBox.shrink();
                    }
                    const id = 'notification-event-reminders';
                    final live = enabled && !queue.pending(id);
                    return SettingsGroup(
                      title: t('other'),
                      rows: [
                        SettingsRow(
                          title: t('events'),
                          enabled: live,
                          trailing: StarBridgeSwitch(
                            label: t('events'),
                            controlKey: const Key(id),
                            value: settings.channels.eventRemindersEnabled,
                            onChanged: !live
                                ? null
                                : (v) => saveNotificationField(
                                    context,
                                    id,
                                    settings,
                                    module.save,
                                    (s) => s.copyWith(
                                      channels: s.channels.copyWith(
                                        eventRemindersEnabled: v,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              if (settings?.localInAppOnly == true && !connected)
                const PlannedSettingsCapabilities(
                  section: SettingsSection.notifications,
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Offstage(
                      offstage: expanded,
                      child: TickerMode(enabled: !expanded, child: main),
                    ),
                    if (expanded) sources,
                  ],
                ),
              ),
              if (settings != null &&
                  (projection.operation ==
                          NotificationSettingsOperation.saving ||
                      failure != null))
                Padding(
                  key: const Key('notification-settings-feedback'),
                  padding: EdgeInsets.symmetric(
                    horizontal: context.tokens.space.xl,
                    vertical: context.tokens.space.sm,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (projection.operation ==
                          NotificationSettingsOperation.saving)
                        KeyedSubtree(
                          key: const Key('notification-settings-saving'),
                          child: HelpSupportWaiting(
                            key: ValueKey((module, _phase)),
                            source: _source,
                            label:
                                '${t('title')} · ${strings.text('privacy.local.saving')}',
                          ),
                        ),
                      if (failure != null)
                        NotificationFailureBanner(
                          messageKey: _failureKey(failure),
                          onRetry: () {
                            queue.clearFailure();
                            return module.refresh();
                          },
                        ),
                    ],
                  ),
                ),
            ],
          );
        }

        if (connected) {
          return NotificationConnectedPanels(
            session: session!,
            builder: (port, activity, play) => page(
              NotificationSourcesConnectedPanel(
                key: _sourcesKey,
                port: port,
                expanded: _expanded,
                onOpen: _open,
              ),
              activity,
              play,
            ),
          );
        }
        if (settings == null || settings.localInAppOnly) {
          return page(null, null, null);
        }
        return page(
          NotificationSourceBrowser(
            key: _sourcesKey,
            rules: settings.sourceRules,
            enabled: enabled && !queue.pending('sources'),
            expanded: _expanded,
            onOpen: _open,
            onModes: (changes) => saveNotificationField(
              context,
              'sources',
              settings,
              module.save,
              (s) => s.copyWith(
                sourceRules: [
                  for (final rule in s.sourceRules)
                    rule.copyWith(mode: changes[rule.sourceRef]),
                ],
              ),
            ),
          ),
          PlayerActivityNotificationPanel(
            settings: settings,
            enabled: enabled && !queue.pending('activity'),
            onSave: (value) => saveNotificationField(
              context,
              'activity',
              settings,
              module.save,
              (s) => s.copyWith(playerActivity: value.playerActivity),
            ),
          ),
          ContinuousPlayReminderPanel(
            settings: settings,
            enabled: enabled && !queue.pending('play'),
            onSave: (value) => saveNotificationField(
              context,
              'play',
              settings,
              module.save,
              (s) => s.copyWith(continuousPlay: value.continuousPlay),
            ),
          ),
        );
      },
    );
  }
}

String _failureKey(NotificationSettingsFailure? failure) => switch (failure) {
  NotificationSettingsFailure.hostUnavailable =>
    'settings.notification.error.hostUnavailable',
  NotificationSettingsFailure.readFailed =>
    'settings.notification.error.readFailed',
  NotificationSettingsFailure.writeFailed =>
    'settings.notification.error.writeFailed',
  NotificationSettingsFailure.writeConflict =>
    'settings.notification.error.writeConflict',
  NotificationSettingsFailure.rallyHotkeyInvalid =>
    'overlay.workspace.hotkeyCaptureInvalid',
  NotificationSettingsFailure.rallyHotkeyReserved =>
    'settings.notification.rallyHotkey.reserved',
  NotificationSettingsFailure.rallyHotkeyDuplicate =>
    'settings.notification.rallyHotkey.duplicate',
  NotificationSettingsFailure.rallyHotkeyMenu =>
    'settings.notification.rallyHotkey.menu',
  NotificationSettingsFailure.rallyHotkeyInformation =>
    'settings.notification.rallyHotkey.information',
  NotificationSettingsFailure.invalidResponse =>
    'settings.notification.error.invalidResponse',
  null => 'settings.notification.error.unavailable',
};

/// A sample rally alert: the Host draws the banner and plays the sound; the
/// Windows notification carries the same sample, never a real rally.
Future<void> _previewRally(
  BridgeClientSession session,
  DesktopNotificationPort? desktop,
  AppStrings strings,
) async {
  try {
    await session.request(
      'notificationSettings.previewRally',
      payload: const {'schemaVersion': 1},
    );
  } on Object {
    // The banner and sound are best effort; the Windows sample still shows.
  }
  await desktop?.show(
    strings.text('settings.notification.channels.rally.sampleTitle'),
    strings.text('settings.notification.channels.rally.sampleBody'),
  );
}

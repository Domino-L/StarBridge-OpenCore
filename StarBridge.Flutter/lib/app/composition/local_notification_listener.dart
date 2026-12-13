import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/notifications/starbridge_notification_toast.dart';
import '../../features/notifications/local_notification_content.dart';
import '../../features/settings/bridge_notification_settings_adapter.dart';
import '../global_quiet/global_quiet_source.dart';
import '../../features/settings/notification_settings_models.dart';
import '../../features/settings/notification_settings_module.dart';
import '../localization/app_strings.dart';
import '../../platform/host/desktop_notification_port.dart';

class LocalNotificationListener extends StatefulWidget {
  const LocalNotificationListener({
    required this.events,
    required this.settings,
    required this.child,
    this.desktop,
    this.quiet,
    this.visibleConversationKey,
    this.menuOwnsNotices,
    super.key,
  });
  final Stream<LocalRoomReminder?> events;
  final NotificationSettingsModule settings;
  final Widget child;
  final DesktopNotificationPort? desktop;
  final ValueListenable<GlobalQuietState>? quiet;
  final String? Function()? visibleConversationKey;
  final bool Function()? menuOwnsNotices;
  @override
  State<LocalNotificationListener> createState() =>
      _LocalNotificationListenerState();
}

class _LocalNotificationListenerState extends State<LocalNotificationListener>
    with WidgetsBindingObserver {
  late StreamSubscription<LocalRoomReminder?> _subscription;
  VoidCallback? _dismiss;
  String? _lastDeliveredRoomReminderId;
  int? _settingsRevision;
  @override
  void initState() {
    super.initState();
    _settingsRevision = widget.settings.projection.value.revision;
    WidgetsBinding.instance.addObserver(this);
    _subscribe();
  }

  void _subscribe() {
    _subscription = widget.events.listen(_receive);
    widget.settings.projection.addListener(_settingsChanged);
    widget.quiet?.addListener(_quietChanged);
  }

  void _clear() {
    _dismiss?.call();
    _dismiss = null;
    unawaited(widget.desktop?.clear());
  }

  void _quietChanged() {
    if (widget.quiet?.value.active == true) _clear();
  }

  void _settingsChanged() {
    final revision = widget.settings.projection.value.revision;
    if (revision != null && revision != _settingsRevision) {
      _settingsRevision = revision;
      _lastDeliveredRoomReminderId = null;
    }
    _clear();
  }

  void _receive(LocalRoomReminder? event) {
    // The reminder stream sends null when the account or source is invalidated.
    if (event == null) _lastDeliveredRoomReminderId = null;
    final reminderId = switch (event) {
      LocalRoomReminder(kind: 'room', reminderId: final id?) when id.isNotEmpty =>
        id,
      _ => null,
    };
    // Deliver the fallback only once for the same reminder ID. Older Hosts
    // omit the ID, so each of their reminders remains eligible for delivery.
    if (reminderId != null && reminderId == _lastDeliveredRoomReminderId) {
      return;
    }
    _clear();
    final projection = widget.settings.projection.value;
    final value = projection.settings;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        event == null ||
        widget.quiet?.value.active == true ||
        // In 0.7.4 only shown suppresses the fallback card. Treat unknown
        // as not shown and deliver a card. Overlay frame receipts are for 0.8.0.
        event.overlayOutcome == 'shown' ||
        ((event.kind == 'direct' || event.kind == 'friend') &&
            widget.menuOwnsNotices?.call() == true) ||
        !projection.canEdit ||
        value == null ||
        event.revision != projection.revision) {
      return;
    }
    final content = localNotificationContent(
      AppStrings.of(context),
      event,
      value.previewMode,
    );
    final activeKey = widget.visibleConversationKey?.call();
    if (event.kind == 'direct' &&
        activeKey != null &&
        event.conversationKeys.isNotEmpty &&
        event.conversationKeys.every((key) => key == activeKey)) {
      return;
    }
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      final desktop = widget.desktop;
      if (desktop != null &&
          event.desktopEligible &&
          value.desktopDeliveryAvailable &&
          value.channels.windowsDesktopEnabled) {
        if (reminderId != null) _lastDeliveredRoomReminderId = reminderId;
        unawaited(
          desktop.show(
            content.title,
            content.message,
            ticket: event.desktopTicket,
          ),
        );
      }
      return;
    }
    if (!value.channels.inAppEnabled) return;
    if (reminderId != null) _lastDeliveredRoomReminderId = reminderId;
    _dismiss = showStarBridgeNotificationToast(
      context,
      source: InteractionSource.programmatic,
      alignment: switch (value.channels.desktopPosition) {
        DesktopNotificationPosition.topLeft => Alignment.topLeft,
        DesktopNotificationPosition.topRight => Alignment.topRight,
        DesktopNotificationPosition.bottomLeft => Alignment.bottomLeft,
        DesktopNotificationPosition.bottomRight => Alignment.bottomRight,
      },
      title: content.title,
      message: content.message,
    );
  }

  @override
  void didUpdateWidget(covariant LocalNotificationListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.events != widget.events ||
        oldWidget.settings != widget.settings) {
      _lastDeliveredRoomReminderId = null;
      _settingsRevision = widget.settings.projection.value.revision;
    }
    if (oldWidget.events != widget.events ||
        oldWidget.settings != widget.settings ||
        oldWidget.desktop != widget.desktop ||
        oldWidget.quiet != widget.quiet) {
      unawaited(oldWidget.desktop?.clear());
      _clear();
      unawaited(_subscription.cancel());
      oldWidget.settings.projection.removeListener(_settingsChanged);
      oldWidget.quiet?.removeListener(_quietChanged);
      _subscribe();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _clear();
  }

  @override
  void dispose() {
    _clear();
    unawaited(_subscription.cancel());
    widget.settings.projection.removeListener(_settingsChanged);
    widget.quiet?.removeListener(_quietChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

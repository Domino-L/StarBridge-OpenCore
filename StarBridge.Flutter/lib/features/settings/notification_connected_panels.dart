import 'package:flutter/material.dart';

import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_continuous_play.dart';
import 'continuous_play_controller.dart';
import 'continuous_play_connected_panel.dart';
import 'player_activity_controller.dart';
import 'player_activity_dialog.dart';
import 'bridge_notification_sources.dart';

/// Device-local domains remain usable if another notification read fails.
class NotificationConnectedPanels extends StatefulWidget {
  const NotificationConnectedPanels({
    required this.session,
    required this.builder,
    super.key,
  });
  final BridgeClientSession session;
  final Widget Function(BridgeNotificationSources, Widget, Widget) builder;
  @override
  State<NotificationConnectedPanels> createState() =>
      _NotificationConnectedPanelsState();
}

class _NotificationConnectedPanelsState
    extends State<NotificationConnectedPanels> {
  late final activity = PlayerActivityController.bridge(widget.session);
  late final sources = BridgeNotificationSources(widget.session);
  late final play = ContinuousPlayController(
    BridgeContinuousPlay(widget.session),
  );
  @override
  void dispose() {
    activity.dispose();
    sources.dispose();
    play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    sources,
    PlayerActivityConnectedPanel(controller: activity, showClose: false),
    ContinuousPlayConnectedPanel(controller: play),
  );
}

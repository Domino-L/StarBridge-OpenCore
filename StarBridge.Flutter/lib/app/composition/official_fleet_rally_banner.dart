import 'package:flutter/widgets.dart';

import '../../features/achievements/leaderboard_place_notice.dart';
import '../../features/official_fleet/official_fleet_rally_views.dart';
import '../../features/settings/notification_settings_models.dart';
import 'app_composition.dart';

/// The shell's rally notice: members see a running main-fleet rally on any
/// page, plus one desktop notification per rally. A confirmed top-100 place
/// shows below it for a few seconds.
Widget officialFleetRallyBanner(AppComposition composition, LayerLink anchor) =>
    CompositedTransformFollower(
      link: anchor,
      showWhenUnlinked: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OfficialFleetRallyNotice(
                controller: composition.officialFleet.rally,
                quiet: composition.globalQuiet,
                desktop: composition.desktopNotifications,
                alertsEnabled: () => rallyAlertsEnabled(composition),
                alertsChanged: composition.notificationSettings.projection,
              ),
              LeaderboardPlaceNotice(session: composition.firstUseSession),
            ],
          ),
        ),
      ),
    );

/// The rally alerts switch. Null while it is not known yet (loading, or a read
/// that failed): a saved "off" must never be overtaken by a default.
bool? rallyAlertsEnabled(AppComposition composition) => rallyAlertsDecision(
  composition.notificationSettings.projection.value,
  hostHasSettings:
      composition.firstUseSession?.hostCapabilities.contains(
        'notificationSettings.read',
      ) ==
      true,
);

/// Only a Host that never offered notification settings keeps the old
/// always-on notice; a Host that has them but could not answer (read failed,
/// bridge disconnected) is unknown until it does.
bool? rallyAlertsDecision(
  NotificationSettingsProjection projection, {
  required bool hostHasSettings,
}) => switch (projection.availability) {
  NotificationSettingsAvailability.available =>
    projection.settings?.channels.rallyAlertsEnabled ?? true,
  NotificationSettingsAvailability.loading => null,
  _ => hostHasSettings ? null : true,
};

import 'package:flutter/material.dart';

import '../../design_system/appearance/dark_surface.dart';
import '../../platform/bridge/activity_protocol.dart';

import '../common/organization_activity_announcements.dart';
import '../common/organization_activity_page.dart';
import '../common/organization_holo_art.dart';
import '../common/social_read_activity.dart';
import 'community_announcements_dialog.dart';
import 'community_announcements_port.dart';
import 'community_bridge_transport.dart';
import 'community_workspace_controller.dart';

bool communityPollsVisible(Object port) =>
    port is CommunityBridgeTransport &&
    ActivityProtocol.of(port.session).visible;

bool communityActivityAvailable(Object port) =>
    communityPollsVisible(port) ||
    port is CommunityAnnouncementsPort && port.announcementsAvailable;

class CommunityActivitySection extends StatefulWidget {
  const CommunityActivitySection({
    required this.port,
    required this.model,
    this.opening,
    super.key,
  });

  final Object port;
  final CommunityWorkspaceController model;
  final ActivityOpening? opening;

  @override
  State<CommunityActivitySection> createState() => _ActivitySectionState();
}

class _ActivitySectionState extends State<CommunityActivitySection> {
  final _pageKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final model = widget.model, port = widget.port;
    final workspace = model.workspace;
    if (workspace == null) return const SizedBox.shrink();
    final announcements = port;
    // Without the activity methods (D151) the same page renders with its
    // poll and schedule rows marked "coming soon" and reads nothing (D204).
    final visible = communityPollsVisible(port);
    if (!visible &&
        (announcements is! CommunityAnnouncementsPort ||
            !announcements.announcementsAvailable)) {
      return const SizedBox.shrink();
    }
    Widget content(
      ActivityAnnouncement? entry,
      VoidCallback? history,
      Widget? create,
      Widget? readFeedback,
    ) => OrganizationActivityPage(
      key: _pageKey,
      title: workspace.name,
      art: OrganizationHoloArt.fromBytes(
        model.image('background') ?? model.image('banner'),
      ),
      session: visible ? (port as CommunityBridgeTransport).session : null,
      opening: visible ? widget.opening : null,
      target: visible ? (type: 'COMMUNITY', id: workspace.code) : null,
      notOffered:
          port is! CommunityBridgeTransport ||
          ActivityProtocol.of(port.session).notOffered,
      announcement: entry,
      history: history,
      announcementAction: create,
      announcementReadFeedback: readFeedback,
    );
    return DarkSurface(
      child:
          announcements is CommunityAnnouncementsPort &&
              announcements.announcementsAvailable
          ? activityAnnouncements(
              CommunityAnnouncementEntry(
                key: ValueKey('activity-announcements:${model.targetRef}'),
                controller: model.announcements,
                port: announcements,
                targetRef: model.targetRef,
              ),
              content,
            )
          : content(null, null, null, null),
    );
  }
}

Widget? communityMemberRefreshProgress(
  CommunityWorkspaceController model,
  SocialReadActivityBinding activity,
  String label,
) => model.showProgress
    ? KeyedSubtree(
        key: ValueKey((model, activity.revision)),
        child: ExcludeSemantics(
          child: SocialReadActivity(
            source: activity.source,
            opening: false,
            label: label,
          ),
        ),
      )
    : null;

/// The workspace's thin read indicator.
Widget communityRefreshProgress(
  CommunityWorkspaceController model,
  SocialReadActivityBinding activity,
  String label,
) => SizedBox(
  height: 2,
  child: model.showProgress
      ? KeyedSubtree(
          key: ValueKey((model, activity.revision)),
          child: SocialReadActivity(
            key: const ValueKey('community-refresh-progress'),
            source: activity.source,
            opening: false,
            label: label,
          ),
        )
      : null,
);

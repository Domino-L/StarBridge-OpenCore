import '../../shared/visible_surface.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../common/organization_activity_announcements.dart';
import '../common/organization_activity_page.dart';
import '../common/organization_holo_art.dart';
import '../../design_system/appearance/dark_surface.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../common/organization_announcement_outcomes_dialog.dart';
import '../common/organization_communication.dart';
import '../communities/community_announcements_copy.dart';
import 'official_fleet_models.dart';
import 'official_fleet_module.dart';
import '../common/organization_activity_reader.dart';
import 'official_fleet_rally.dart';
import 'official_fleet_rally_views.dart';

ActivityOrganization officialFleetActivityTarget(String sourceRef) => (
  type: 'OFFICIAL_FLEET',
  id: sourceRef.substring(sourceRef.indexOf(':') + 1),
);

Future<void> Function(bool Function())? prepareFleetActivityReprobe(
  OfficialFleetModule module,
) {
  final session = officialFleetActivityBridge(module);
  if (session == null) return null;
  final protocol = ActivityProtocol.of(session);
  if (!protocol.canReprobe) return null;
  final stamp = protocol.navigationStamp;
  final revision = module.contextRevision;
  return (current) async {
    final source = module.projection.value.fleet?.sourceRef;
    if (source == null ||
        !current() ||
        protocol.navigationStamp != stamp ||
        module.contextRevision != revision) {
      return;
    }
    final opening = protocol.opening(
      officialFleetActivityTarget(source),
      current: () =>
          current() &&
          revision == module.contextRevision &&
          source == module.projection.value.fleet?.sourceRef,
    );
    if (opening != null) await reprobeOrganizationActivities(session, opening);
  };
}

class OfficialFleetActivitySection extends StatefulWidget {
  const OfficialFleetActivitySection({
    required this.rally,
    required this.communication,
    required this.fleet,
    this.session,
    this.opening,
    super.key,
  });

  final OfficialFleetRallyController rally;
  final OrganizationCommunication communication;
  final OfficialFleetSummary fleet;
  final BridgeClientSession? session;
  final ActivityOpening? opening;

  @override
  State<OfficialFleetActivitySection> createState() => _ActivitySectionState();
}

class _ActivitySectionState extends State<OfficialFleetActivitySection>
    with VisibleSurface<OfficialFleetActivitySection> {
  @override
  void surfaceVisibilityChanged(bool visible, bool initial) =>
      _scheduleExpiry();
  final _pageKey = GlobalKey();
  Timer? _expiry;

  void _scheduleExpiry() {
    _expiry?.cancel();
    if (!surfaceVisible) return;
    final controller = widget.rally;
    final remaining = controller.current?.expiresAt.difference(
      controller.now(),
    );
    if (remaining != null && remaining > Duration.zero) {
      _expiry = Timer(remaining, () => setState(() {}));
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DarkSurface(
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.rally, widget.communication]),
      builder: (context, _) {
        final rally = widget.rally;
        final communication = widget.communication;
        // Without the activity methods (D151) the same page renders with its
        // poll and schedule rows marked "coming soon" and reads nothing (D204).
        final session = widget.session;
        final visible = session != null && ActivityProtocol.of(session).visible;
        _scheduleExpiry();
        final fleet = widget.fleet;
        final profile = fleet.profile;
        final current = rally.current;
        final live = current?.activeAt(rally.now()) == true;
        Widget content(
          ActivityAnnouncement? entry,
          VoidCallback? history,
          Widget? create,
          Widget? readFeedback,
        ) => OrganizationActivityPage(
          key: _pageKey,
          title: fleet.name,
          art: OrganizationHoloArt.fromUrl(
            profile?.backgroundUrl ?? profile?.bannerUrl,
          ),
          session: visible ? session : null,
          opening: visible ? widget.opening : null,
          target: visible ? officialFleetActivityTarget(fleet.sourceRef) : null,
          profileSourceRef: fleet.sourceRef,
          notOffered:
              session == null || ActivityProtocol.of(session).notOffered,
          announcement: entry,
          history: history,
          announcementAction: create,
          announcementReadFeedback: readFeedback,
          rally: live
              ? OfficialFleetRallyStrip(controller: rally, activityStage: true)
              : null,
          rallyFallback: current != null && (live || rally.canStart)
              ? OfficialFleetRallyStrip(controller: rally)
              : null,
          rallyStart: OfficialFleetRallyStartButton(controller: rally),
        );
        return communication.announcementsAvailable
            ? activityAnnouncements(
                communication.announcement(expanded: true),
                content,
              )
            : content(null, null, null, null);
      },
    ),
  );
}

/// Only where announcements are read or managed.
Widget officialFleetAnnouncementOutcomesFor(
  OrganizationCommunication communication,
  OfficialFleetWorkspaceSection section,
) => switch (section) {
  OfficialFleetWorkspaceSection.broadcasts ||
  OfficialFleetWorkspaceSection.manage => officialFleetOwnAnnouncementOutcomes(
    communication,
  ),
  _ => const SizedBox.shrink(),
};

Widget officialFleetOwnAnnouncementOutcomes(
  OrganizationCommunication communication,
) => AnimatedBuilder(
  animation: communication,
  builder: (context, _) => !communication.announcementOutcomesAvailable
      ? const SizedBox.shrink()
      : Align(
          alignment: Alignment.centerRight,
          child: StarBridgeActionButton(
            controlKey: const Key('official-fleet-announcement-outcomes'),
            kind: StarBridgeActionKind.quiet,
            onActivate: (_) => showOrganizationAnnouncementOutcomes(
              context,
              communication.announcementOutcomes!,
            ),
            child: Text(communityAnnouncementText(context, 'ownOutcomes')),
          ),
        ),
);

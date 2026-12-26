import '../../shared/relay_service_banner.dart';

import 'dart:async';

import '../../shared/visible_surface.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../platform/bridge/activity_protocol.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/surfaces/light_visual_shadow_scope.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../common/organization_hangar_sharing.dart';
import '../common/organization_holo_art.dart';
import '../common/organization_workspace_frame.dart';
import '../common/relay_migrated_page.dart';
import '../communities/community_hangar_sharing_dialog.dart';
import '../communities/community_ships_copy.dart';
import '../communities/community_ships_port.dart';
import '../settings/local_privacy_controller.dart';
import '../settings/organization_notification_leave_guard.dart';
import 'official_fleet_activity_section.dart';
import 'official_fleet_backdrop.dart';
import 'official_fleet_first_sharing_choice.dart';
import 'official_fleet_models.dart';
import 'official_fleet_module.dart';
import 'official_fleet_support_views.dart';
import 'official_fleet_workspace.dart';

class OfficialFleetPage extends StatefulWidget {
  const OfficialFleetPage({
    required this.module,
    this.visibility,
    this.sharedShipsPort,
    this.hangarSharingPort,
    this.privacy,
    this.activityDestination,
    this.consumeActivityDestination,
    super.key,
  });
  final ValueNotifier<bool>? visibility;
  final CommunityShipsPort? sharedShipsPort;
  final OrganizationHangarSharingPort? hangarSharingPort;
  final OfficialFleetModule module;
  final LocalPrivacyController? privacy;
  final ValueListenable<(String, int, int, ActivityOpening?)?>?
  activityDestination;
  final bool Function(int serial)? consumeActivityDestination;
  @override
  State<OfficialFleetPage> createState() => _OfficialFleetPageState();
}

class _OfficialFleetPageState extends State<OfficialFleetPage>
    with VisibleSurface<OfficialFleetPage> {
  final _visibility = ValueNotifier(false);
  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    _syncVisibility();
    if (widget.visibility == null && visible && !initial && surfaceResuming) {
      scheduleMicrotask(() {
        if (mounted && surfaceVisible) unawaited(widget.module.refresh());
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.visibility?.addListener(_syncVisibility);
  }

  void _syncVisibility() {
    final visible = surfaceVisible && (widget.visibility?.value ?? true);
    _visibility.value = visible;
    // Only the menu pauses the module: in the client the rally keeps reading
    // on every page (shell banner, online count) as before.
    if (widget.visibility != null) {
      setMenuFleetRetentionActive(widget.module, visible);
    }
  }

  @override
  void didUpdateWidget(OfficialFleetPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.module != widget.module && oldWidget.visibility != null) {
      setMenuFleetRetentionActive(oldWidget.module, false);
    }
    oldWidget.visibility?.removeListener(_syncVisibility);
    widget.visibility?.addListener(_syncVisibility);
    _syncVisibility();
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_syncVisibility);
    if (widget.visibility != null) {
      setMenuFleetRetentionActive(widget.module, false);
    }
    _visibility.dispose();
    super.dispose();
  }

  OfficialFleetWorkspaceSection _section =
      OfficialFleetWorkspaceSection.members;
  String? _sourceRef;
  Object? _contextKey;
  int? _openedActivity;
  ActivityOpening? _opening;

  @override
  Widget build(BuildContext context) => LightVisualShadowScope(
    child: VisibleSurfaceScope(
      visible: _visibility,
      child: ValueListenableBuilder<bool>(
        valueListenable: _visibility,
        builder: (context, visible, child) =>
            TickerMode(enabled: visible, child: child!),
        child: RelayMigratedGate(
          service: RelayService.officialFleet,
          read: () => unawaited(widget.module.refresh()),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.activityDestination,
              relayServices,
            ]),
            builder: (context, _) => ServicePage(const [
              RelayService.officialFleet,
              RelayService.presence,
              RelayService.shipImages,
            ], child: _buildPage(context)),
          ),
        ),
      ),
    ),
  );
  Widget _buildPage(
    BuildContext context,
  ) => ValueListenableBuilder<OfficialFleetProjection>(
    valueListenable: widget.module.projection,
    builder: (context, projection, _) {
      Widget content;
      if (projection.availability == OfficialFleetAvailability.available) {
        final sourceRef = projection.fleet!.sourceRef;
        final contextKey = (widget.module, widget.module.contextRevision);
        if (_sourceRef != sourceRef || _contextKey != contextKey) {
          _sourceRef = sourceRef;
          _contextKey = contextKey;
          _section = OfficialFleetWorkspaceSection.members;
          _openedActivity = null;
          _opening = null;
        }
        final request = widget.activityDestination?.value;
        if (request != null &&
            request.$2 == widget.module.contextRevision &&
            sourceRef == 'officialFleet:${request.$1}' &&
            request.$3 != _openedActivity &&
            (widget.consumeActivityDestination?.call(request.$3) ?? true)) {
          if (request.$4?.current ?? true) {
            _openedActivity = request.$3;
            _opening = request.$4;
            _section = OfficialFleetWorkspaceSection.broadcasts;
          }
        }
        content = OfficialFleetWorkspace(
          key: ValueKey((contextKey, sourceRef)),
          projection: projection,
          module: widget.module,
          section: _section,
          activityOpen: _openedActivity,
          opening: _opening,
          sharedShipsPort: widget.sharedShipsPort,
          hangarSharingPort: widget.hangarSharingPort,
          onSectionChanged: (value) async {
            if (value == _section) return true;
            if (!await confirmOrganizationNotificationLeave() ||
                !mounted ||
                _contextKey != contextKey ||
                _sourceRef != sourceRef) {
              return false;
            }
            setState(() {
              _section = value;
              _opening = null;
            });
            return true;
          },
        );
        // The holo header is full-bleed: the workspace owns its own insets.
        final profile = projection.fleet?.profile;
        return OfficialFleetBackdrop(
          art: OrganizationHoloArt.fromUrl(profile?.backgroundUrl),
          activityArt: OrganizationHoloArt.fromUrl(
            profile?.backgroundUrl ?? profile?.bannerUrl,
          ),
          child: widget.privacy == null
              ? content
              : OfficialFleetFirstSharingChoice(
                  key: ValueKey((contextKey, sourceRef, widget.privacy)),
                  controller: widget.privacy!,
                  sourceRef: sourceRef,
                  child: content,
                ),
        );
      } else {
        if (projection.availability != OfficialFleetAvailability.loading) {
          _sourceRef = null;
        }
        content = SingleChildScrollView(
          child: Column(
            children: [
              LoadingContentProbe(
                route: '/fleet',
                status:
                    projection.availability == OfficialFleetAvailability.loading
                    ? LoadingContentStatus.waiting
                    : LoadingContentStatus.unavailable,
                child: switch (projection.availability) {
                  OfficialFleetAvailability.loading =>
                    const OfficialFleetLoadingView(),
                  OfficialFleetAvailability.signedOut =>
                    const OfficialFleetSignedOutView(),
                  OfficialFleetAvailability.notMember =>
                    OfficialFleetNotMemberView(onRetry: widget.module.refresh),
                  _ => OfficialFleetUnavailableView(
                    failureKey:
                        projection.failureKey ??
                        'officialFleet.error.unavailable',
                    onRetry: widget.module.refresh,
                  ),
                },
              ),
              if (projection.availability !=
                      OfficialFleetAvailability.signedOut &&
                  projection.availability != OfficialFleetAvailability.loading)
                officialFleetOwnAnnouncementOutcomes(
                  widget.module.communication,
                ),
              if (widget.hangarSharingPort?.available == true &&
                  projection.availability !=
                      OfficialFleetAvailability.signedOut &&
                  projection.availability != OfficialFleetAvailability.loading)
                StarBridgeActionButton(
                  controlKey: const ValueKey('official-fleet-own-sharing'),
                  onActivate: (_) => showStarBridgeDialog<bool>(
                    context,
                    useRootNavigator: false,
                    barrierDismissible: false,
                    builder: (_) => CommunityHangarSharingDialog.editor(
                      editor: widget.hangarSharingPort,
                    ),
                  ),
                  child: Text(communityShipsText(context, 'ownSharingTitle')),
                ),
            ],
          ),
        );
      }
      return OrganizationWorkspacePage(
        child: OrganizationWorkspaceSurface(child: content),
      );
    },
  );
}

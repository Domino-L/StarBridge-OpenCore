import '../../platform/bridge/bridge_client_session.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../platform/bridge/activity_protocol.dart';
import 'official_fleet_activity_section.dart';

import '../../app/feature_registry.dart';
import '../../design_system/theme/classic_font_scope.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'official_fleet_module.dart';
import 'official_fleet_page.dart';
import '../communities/community_ships_port.dart';
import '../common/organization_hangar_sharing.dart';
import '../settings/bridge_notification_sources.dart';
import '../settings/local_privacy_controller.dart';
import '../settings/organization_personal_settings.dart';
import '../settings/organization_notification_leave_guard.dart';

FeatureDescriptor createOfficialFleetFeature(
  OfficialFleetModule module, {
  CommunityShipsPort? sharedShipsPort,
  OrganizationHangarSharingPort? hangarSharingPort,
  LocalPrivacyController? privacy,
  BridgeClientSession? eventSession,
  ValueListenable<bool>? scmOnly,
  NotificationSourcesPort Function()? notificationSources,
  VoidCallback? onPageShown,
}) {
  final activity = ValueNotifier<(String, int, int, ActivityOpening?)?>(null);
  var serial = 0;
  var consumedSerial = 0;
  return FeatureDescriptor(
    id: 'official-fleet',
    route: '/fleet',
    labelKey: 'navigation.officialFleet',
    descriptionKey: 'navigation.officialFleet.description',
    icon: StarBridgeIconSemantic.officialFleet,
    navigationRegion: NavigationRegion.primary,
    order: 10,
    attentionCount: module.communication.attentionCount,
    confirmLeave: (_) => confirmOrganizationNotificationLeave(),
    prepareExplicitOpen: () => prepareFleetActivityReprobe(module),
    openSection: (section) {
      if (!section.startsWith('activities:')) return;
      activity.value = (
        section.substring('activities:'.length),
        module.contextRevision,
        ++serial,
        null,
      );
    },
    openActivity: (opening) => activity.value = (
      opening.target.id,
      module.contextRevision,
      ++serial,
      opening,
    ),
    onDispose: activity.dispose,
    buildDestination: (_) => _PageShown(
      onShown: () {
        onPageShown?.call();
        module.entered();
      },
      child: ClassicFontScope(
        child: OrganizationPersonalSettings(
          privacy: privacy,
          eventSession: eventSession,
          scmOnly: scmOnly,
          notificationSources: notificationSources,
          child: OfficialFleetPage(
            module: module,
            sharedShipsPort: sharedShipsPort,
            hangarSharingPort: hangarSharingPort,
            privacy: privacy,
            activityDestination: activity,
            consumeActivityDestination: (requestSerial) {
              if (requestSerial <= consumedSerial) return false;
              consumedSerial = requestSerial;
              return true;
            },
          ),
        ),
      ),
    ),
  );
}

/// Tells the overlay the main fleet page is the one on screen, so "follow the
/// current page" shows the main fleet. Like the organization workspace, only a
/// visible page announces itself, never a prefetched or hidden one.
class _PageShown extends StatelessWidget {
  const _PageShown({required this.onShown, required this.child});
  final VoidCallback onShown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (TickerMode.valuesOf(context).enabled &&
        NativeViewportScope.isActive(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted &&
            TickerMode.valuesOf(context).enabled &&
            NativeViewportScope.isActive(context)) {
          onShown();
        }
      });
    }
    return child;
  }
}

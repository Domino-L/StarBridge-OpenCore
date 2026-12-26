import 'official_fleet_members_module_api.dart';
import 'official_fleet_members_port.dart';

abstract interface class FleetMemberSurface {
  void updateVisibility(bool visible, {required bool retryOnly});
  OfficialFleetMembersSummaryPort? get managementSummary;
}

OfficialFleetMembersSummaryPort? fleetManagementSummary(
  OfficialFleetMembersModule module,
) => module is FleetMemberSurface
    ? (module as FleetMemberSurface).managementSummary
    : null;

/// Pauses timers without discarding the retained member query or snapshot.
void setFleetMembersVisible(OfficialFleetMembersModule module, bool visible) {
  if (module case final FleetMemberSurface surface) {
    surface.updateVisibility(visible, retryOnly: false);
  }
}

/// Members and chat own retries independently of fleet retention.
void setOfficialFleetMembersRetryVisible(
  OfficialFleetMembersModule module,
  bool visible,
) {
  if (module case final FleetMemberSurface surface) {
    surface.updateVisibility(visible, retryOnly: true);
  }
}

import 'official_fleet_members_models.dart';

abstract interface class OfficialFleetMembersPort {
  Stream<void> get invalidations;

  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  );

  Future<void> close();
}

/// Reads additional roster pages without replacing the existing activity wait.
abstract interface class OfficialFleetMembersSummaryPort {
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery query,
  );
}

/// Optional reads owned by the existing activity scheduler, never a page timer.
abstract interface class OfficialFleetMembersActivityPort {
  Stream<void> get runtimeChanges;
  Stream<void> get runtimeScopeInvalidations;
  void setRuntimeActivityVisible(bool visible);
  void retireRuntimeActivity();
}

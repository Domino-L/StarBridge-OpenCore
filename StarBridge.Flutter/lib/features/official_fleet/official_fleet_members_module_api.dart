import 'package:flutter/foundation.dart';

import 'official_fleet_members_models.dart';
import 'official_fleet_self_presence.dart';

abstract interface class OfficialFleetMembersModule {
  ValueListenable<OfficialFleetMemberDirectoryProjection> get projection;
  ValueListenable<String?> get selectedMemberRef;
  ValueListenable<OfficialFleetMemberDirectoryProjection> get realtimeSummary;
  double get scrollOffset;
  void selectMember(String? memberRef);
  void rememberScrollOffset(double value);
  void setRuntimeActivityVisible(bool visible);

  Future<void> open(String sourceRef);
  Future<void> search(String value);
  Future<void> setFilter(OfficialFleetMemberFilter value);
  Future<void> setPageSize(int value);
  Future<void> goToPage(int value);
  Future<void> refresh({bool silent = false});
  void bindSelfPresence(
    Listenable changes,
    OfficialFleetSelfPresence Function(String sourceRef) read,
  );
  void reset({bool preserveQuery = false});
  void dispose();

  /// 0.7.4 TODO 83: fires when the directory loses member data a profile page
  /// may have been opened from (linked data cleared on a transient failure,
  /// an authorization or identity failure, another fleet, reset, dispose).
  Stream<void> get linkedDataRevocations;
}

import 'official_fleet_members_models.dart';

bool sameOfficialFleetMembersQuery(
  OfficialFleetMemberDirectoryQuery a,
  OfficialFleetMemberDirectoryQuery b,
) =>
    a.sourceRef == b.sourceRef &&
    a.search == b.search &&
    a.filter == b.filter &&
    a.pageNumber == b.pageNumber &&
    a.pageSize == b.pageSize;

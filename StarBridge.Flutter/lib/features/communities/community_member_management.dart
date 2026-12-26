import 'community_roles_port.dart';
import 'community_logs_port.dart';
import 'community_workspace_port.dart';

class CommunityManagementAccess {
  CommunityManagementAccess(
    CommunityWorkspacePort port,
    CommunityWorkspace workspace,
  ) {
    final access = workspace.access;
    final owner = access['isOwner'] == true;
    roles =
        port is CommunityRolesPort &&
        (port as CommunityRolesPort).rolesAvailable &&
        (owner || access['canEditProfile'] == true);
    members = owner || access['canRemoveMembers'] == true || roles;
    audit =
        port is CommunityLogsPort &&
        (port as CommunityLogsPort).logsAvailable &&
        access['canViewLogs'] == true;
  }
  late final bool members, roles, audit;
  bool get visible => members || roles || audit;
}

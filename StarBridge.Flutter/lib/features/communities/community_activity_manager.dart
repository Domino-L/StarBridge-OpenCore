import 'community_roles_port.dart';
import 'community_workspace_port.dart';

String? _fixedAdministratorTitle(List<CommunityRole> roles) {
  final role = roles
      .where((row) => row.system && row.key == 'fleet_deputy_commander')
      .firstOrNull;
  if (role == null) return null;
  final title = role.name.trim().toLowerCase();
  return roles.where((row) => row.name.trim().toLowerCase() == title).length ==
          1
      ? role.name
      : null;
}

bool _isFixedAdministrator(CommunityWorkspace page, String title) =>
    page.members.any(
      (row) =>
          row.isSelf &&
          row.roleTitle.trim().toLowerCase() == title.trim().toLowerCase(),
    );

bool knownCommunityActivityManager(
  CommunityWorkspace? workspace,
  List<CommunityRole> roles,
) {
  if (workspace == null) return false;
  if (workspace.access['isOwner'] == true) return true;
  final title = _fixedAdministratorTitle(roles);
  return title != null && _isFixedAdministrator(workspace, title);
}

/// The visible roster may be searched or paged. On an inconclusive first
/// permission read, use the usual workspace projection filtered to this role.
Future<bool> confirmCommunityActivityManager(
  CommunityWorkspacePort port,
  CommunityEditingRoles roles,
) async {
  final title = _fixedAdministratorTitle(roles.roles);
  if (title == null) return false;
  try {
    int? offset = 0;
    while (offset != null) {
      final page = await port.readWorkspace(roles.targetRef, title, offset);
      if (page.code != roles.code || page.offset != offset) return false;
      if (_isFixedAdministrator(page, title)) return true;
      offset = page.next;
    }
  } on Object {
    // An unavailable identity projection cannot authorize this section.
  }
  return false;
}

import 'package:flutter/widgets.dart';

import '../../design_system/icons/standard_icon.dart';
import '../common/organization_governance_settings.dart';
import '../common/organization_member_management_shell.dart';

Iterable<OrganizationGovernancePane> fleetMemberManagement({
  required Object identity,
  required Widget Function(bool members)? roles,
  required Widget Function()? ranks,
  required Widget Function()? activity,
  required Widget Function()? audit,
}) sync* {
  final tabs = [
    if (roles != null) ...[
      MemberManagementTab(
        'members',
        (_) => roles(true),
        bounded: true,
        slot: 'roles',
      ),
      MemberManagementTab('roles', (_) => roles(false), bounded: true),
    ],
    if (ranks != null) MemberManagementTab('ranks', (_) => ranks()),
    if (activity != null) MemberManagementTab('activity', (_) => activity()),
    if (audit != null) MemberManagementTab('audit', (_) => audit()),
  ];
  if (tabs.isEmpty) return;
  yield OrganizationGovernancePane(
    id: memberManagement,
    retainState: true,
    ownsScroll: true,
    group: 'teamGroup',
    icon: StandardIconSemantic.adminPanelSettings,
    builder: (_) =>
        OrganizationMemberManagementShell(key: ValueKey(identity), tabs: tabs),
  );
}

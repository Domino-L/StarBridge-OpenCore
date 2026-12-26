import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';
import 'member_version_test.dart' show openFleet, choose;

void main() {
  testWidgets('A succeeds, B fails, retry sends B only', (t) async {
    final p = ManagementFake();
    (p.pages['getMembers']!['members'] as List)
            .first['officialFleetRoleEditable'] =
        true;
    p.pages['readMemberRoles']!['grants'] = [];
    final a = governanceRows(templates()['roles']).single;
    p.pages['readRoleTemplates']!['roles'] = [
      a,
      {
        ...a,
        'roleKey': 'b',
        'metadata': {...(a['metadata'] as GovernanceRow), 'displayName': '后勤'},
      },
    ];
    p.outcomes.addAll(['accepted', 'notAllowed', 'accepted']);
    await openFleet(t, p);
    await choose(t, ['成员甲', '批量操作', '批量设置角色', '召集员', '后勤', '确认']);
    expect(find.text('部分成功 1'), findsOneWidget);
    expect(find.textContaining('召集员 成功'), findsOneWidget);
    expect(find.textContaining('后勤 失败'), findsOneWidget);
    await choose(t, ['重试失败的']);
    expect(p.writes.map((w) => w.$2['roleKey']), ['rally-lead', 'b', 'b']);
    expect(find.textContaining('成功 1'), findsWidgets);
  });
  testWidgets('stale permission version needs a new confirmed assignment', (
    t,
  ) async {
    final p = ManagementFake();
    (p.pages['getMembers']!['members'] as List)
            .first['officialFleetRoleEditable'] =
        true;
    (p.pages['readRoleTemplates']!['roles'] as List)
            .first['permissionVersion'] =
        2;
    await openFleet(t, p);
    await choose(t, ['成员甲', '批量操作', '批量设置角色', '召集员', '确认']);
    expect(p.writes.single.$2['expectedRolePermissionVersion'], 2);
  });
}

import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/communities/community_member_role_port.dart';

import '../communities/community_member_role_dialog_test.dart'
    show openAssignment;
import '../communities/community_member_role_test.dart' show MemberRoleFake;

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_role_dialog.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';

void main() {
  testWidgets('same-role conflict keeps G1 removal and protects G2', (t) async {
    final p = ManagementFake();
    addTearDown(p.changes.close);
    final a = governanceRows(templates()['roles']).single;
    final roles = [
      a,
      {
        ...a,
        'roleKey': 'b',
        'metadata': {...(a['metadata'] as GovernanceRow), 'displayName': 'B'},
      },
    ];
    p.pages['readRoleTemplates']!['roles'] = roles;
    final grants = p.pages['readMemberRoles']!['grants'] as List;
    final first = grants.single as GovernanceRow;
    first['grantId'] = 'G1';
    p.onWrite = (command, fields) async {
      if (p.writes.length == 1) {
        grants.add({...first, 'grantId': 'G2', 'version': 2});
        return 'conflict';
      }
      if (command == 'assignRole') {
        grants.add({...first, 'roleKey': 'b', 'grantId': 'B'});
      } else {
        grants.removeWhere((g) => g['grantId'] == fields['grantId']);
      }
      return 'accepted';
    };
    await pumpDialog(
      t,
      OfficialFleetMemberRoleDialog(
        port: p,
        source: source,
        member: member(),
        roles: roles,
        onChanged: (_) async {},
        onAuthorityRead: () async {},
      ),
    );
    Future<void> tap(String id) async {
      await t.tap(find.byKey(Key(id)));
      await t.pumpAndSettle();
    }

    await tap('assign-option-rally-lead');
    await tap('assign-option-b');
    await tap('member-role-assign');
    expect(find.textContaining('去掉 召集员 1/2'), findsOneWidget);
    await tap('assign-option-b');
    expect(find.text('去掉 召集员 1/2'), findsOneWidget);
    await tap('assign-option-b');
    await tap('member-role-assign');
    expect(p.writes.map((w) => w.$1), [
      'assignRole',
      'assignRole',
      'revokeRole',
    ]);
    expect(p.writes.last.$2['grantId'], 'G1');
    expect(p.writes.last.$2['expectedGrantVersion'], 1);
    expect(grants.map((g) => g['grantId']), ['G2', 'B']);
    await tap('assign-option-rally-lead');
    expect(p.writes, hasLength(3));
    await tap('member-role-assign');
    expect(p.writes.last.$2['grantId'], 'G2');
    expect(p.writes.last.$2['expectedGrantVersion'], 2);
    expect(grants.single['grantId'], 'B');
  });

  testWidgets(
    'community replay still requires explicit replacement confirmation',
    (t) async {
      final p = MemberRoleFake()
        ..outcome = const CommunityMemberRoleOutcome(
          'rejected',
          error: 'conflict',
        );
      await openAssignment(t, p);
      Future<void> tap(String id) async {
        await t.tap(find.byKey(Key(id)));
        await t.pumpAndSettle();
      }

      await tap('assign-option-custom_navigation');
      await tap('member-role-save');
      await tap('member-role-confirm-accept');
      expect(p.reads, 1);
      await tap('member-role-reload');
      await tap('member-role-confirm-accept');
      await tap('member-role-replay');
      await tap('member-role-save');
      expect(p.writes, 1);
      expect(find.textContaining('基础成员 → 领航员'), findsOneWidget);
      await tap('member-role-confirm-cancel');
      expect(p.writes, 1);
    },
  );
  testWidgets('retry replays adding B without removing concurrent C', (
    t,
  ) async {
    final p = ManagementFake();
    addTearDown(p.changes.close);
    final a = governanceRows(templates()['roles']).single;
    final roles = [
      a,
      for (final k in ['b', 'c'])
        {
          ...a,
          'roleKey': k,
          'metadata': {...(a['metadata'] as GovernanceRow), 'displayName': k},
        },
    ];
    p.pages['readRoleTemplates']!['roles'] = roles;
    p.onWrite = (_, fields) async {
      final grants = p.pages['readMemberRoles']!['grants'] as List;
      final k = p.writes.length == 1 ? 'c' : 'b';
      grants.add({
        ...grants.first as GovernanceRow,
        'grantId': k,
        'roleKey': k,
      });
      return k == 'c' ? 'conflict' : 'accepted';
    };
    await pumpDialog(
      t,
      OfficialFleetMemberRoleDialog(
        port: p,
        source: source,
        member: member(),
        roles: roles,
        onChanged: (_) async {},
        onAuthorityRead: () async {},
      ),
    );
    for (final id in [
      'assign-option-b',
      'member-role-assign',
      'member-role-assign',
    ]) {
      await t.tap(find.byKey(Key(id)));
      await t.pumpAndSettle();
      expect(find.textContaining('去掉 c'), findsNothing);
    }
    expect(p.writes.map((w) => (w.$1, w.$2['roleKey'])), [
      ('assignRole', 'b'),
      ('assignRole', 'b'),
    ]);
  });
}

import 'package:starbridge_flutter/features/communities/community_workspace_controller.dart';

import '../communities/community_member_role_test.dart' show MemberRoleFake;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:starbridge_flutter/features/common/organization_role_assign_dialog.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_role_dialog.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/communities/community_management_directory.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';

import '../communities/community_workspace_test.dart' show workspacePayload;
import '../official_fleet/official_fleet_governance_test_support.dart';

void _windowsTest(String name, WidgetTesterCallback body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  _windowsTest('multi-select writes only the delta with refreshed revision', (
    t,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    final role = governanceRows(templates()['roles']).first;
    final page = memberPage();
    final old = governanceRows(page['grants']).first;
    final keep = {...old, 'roleKey': 'keep', 'grantId': 'keep'};
    port.pages['readMemberRoles'] = {
      ...page,
      'grants': [old, keep],
    };
    port.onWrite = (command, _) async {
      port.pages['readMemberRoles'] = {
        ...page,
        'policyRevision': 99,
        'grants': [
          if (command == 'assignRole') old,
          keep,
          {...old, 'roleKey': 'new', 'grantId': 'new'},
        ],
      };
      return 'accepted';
    };
    await pumpDialog(
      t,
      OfficialFleetMemberRoleDialog(
        port: port,
        source: source,
        member: member(),
        roles: [
          role,
          for (final k in ['keep', 'new'])
            {
              ...role,
              'roleKey': k,
              'metadata': {'displayName': k == 'keep' ? '医疗' : '侦察'},
            },
        ],
        onChanged: (_) async {},
        onAuthorityRead: () async {},
      ),
    );
    for (final k in ['rally-lead', 'new']) {
      await t.tap(find.byKey(ValueKey('assign-option-$k')));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('member-role-assign')));
    await t.pumpAndSettle();
    expect(port.writes.map((e) => e.$1), ['assignRole', 'revokeRole']);
    expect(port.writes.first.$2['roleKey'], 'new');
    expect(port.writes.last.$2['grantId'], old['grantId']);
    expect(port.writes.last.$2['expectedPolicyRevision'], 99);
  });
  _windowsTest('unknown keeps original intent and rereads', (t) async {
    final port = ManagementFake()
      ..outcomes.addAll(['operationOutcomeUnknown', 'duplicate']);
    addTearDown(port.changes.close);
    await pumpDialog(
      t,
      OfficialFleetMemberRoleDialog(
        port: port,
        source: source,
        member: member(),
        roles: governanceRows(templates()['roles']),
        onChanged: (_) async {},
        onAuthorityRead: () async {},
      ),
    );
    await t.tap(find.byKey(const ValueKey('assign-option-rally-lead')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('member-role-assign')));
    await t.pumpAndSettle();
    expect(port.reads.length, 2);
    expect(find.text('回执未定'), findsOneWidget);
    await t.tap(find.text('重试原操作'));
    await t.pumpAndSettle();
    expect(port.writes.first.$2, port.writes.last.$2);
    expect(port.writes.length, 2);
  });
  _windowsTest('community menu keeps both locked actions with reasons', (
    t,
  ) async {
    final port = MemberRoleFake();
    addTearDown(port.changes.close);
    final data = workspacePayload();
    final member = (data['members'] as List).first as Map<String, Object?>;
    (data['access'] as Map)['isOwner'] = true;
    final page = CommunityWorkspace.parse({
      ...data,
      'totalCount': 2,
      'matchedCount': 2,
      'members': [
        member,
        {...member, 'memberRef': 'c' * 32, 'isSelf': false, 'isOwner': true},
      ],
    });
    port.reader = (_, _, _) async => page;
    final model = CommunityWorkspaceController(port, page.targetRef)
      ..workspace = page;
    addTearDown(model.dispose);
    await pump(
      t,
      SizedBox(
        height: 640,
        child: CommunityManagementDirectory(
          model: model,
          port: port,
          openDialog: (_) => throw StateError('locked'),
          contextInvalidations: port.invalidations,
        ),
      ),
    );
    final menus = t
        .widgetList<StarBridgeMenuAnchor>(find.byType(StarBridgeMenuAnchor))
        .where((m) => m.entries.any((e) => e.id == 'assign'))
        .toList();
    expect(menus.length, 2);
    for (final menu in menus) {
      expect(menu.entries.map((e) => e.id), ['assign', 'remove']);
      expect(menu.entries.every((e) => e.onActivate == null), true);
      expect(menu.entries.map((e) => e.disabledReason).toSet(), {
        menu == menus.first ? '不能对自己执行此操作' : '请先转让会长身份',
      });
    }
  });
  _windowsTest('community single selection and protected identities', (
    t,
  ) async {
    Set<String> chosen = {'a'};
    final original =
        (workspacePayload()['members'] as List).first as Map<String, Object?>;
    await pump(
      t,
      Builder(
        builder: (context) => Column(
          children: [
            for (final owner in [true, false])
              Text(
                communityManagementLock(
                  context,
                  CommunityWorkspaceMember.parse({
                    ...original,
                    'isOwner': owner,
                    'isSelf': !owner,
                  }),
                  true,
                )!,
              ),
            OrganizationRoleAssignDialog(
              options: const [
                OrganizationRoleOption('a', '医疗', null),
                OrganizationRoleOption('b', '侦察', null),
              ],
              initial: chosen,
              selected: chosen,
              onChanged: (v) => chosen = v,
            ),
          ],
        ),
      ),
    );
    expect(find.text('请先转让会长身份'), findsOneWidget);
    expect(find.text('不能对自己执行此操作'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('assign-option-b')));
    expect(chosen, {'b'});
  });
  _windowsTest(
    'rank one, leader and self can edit; external rank is verbatim',
    (t) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      port.pages['getMembers']!['members'] = [
        {...member(rank: 1), 'organizationRank': '首领'},
        {...member(self: true), 'organizationRank': 'Officer'},
      ];
      await pump(
        t,
        SizedBox(
          height: 700,
          child: OfficialFleetRoleSettings(
            port: port,
            source: source,
            summary: port,
            showMembers: true,
            onAuthorityRead: () async {},
          ),
        ),
      );
      expect(find.text('首领'), findsOneWidget);
      expect(find.text('Officer'), findsOneWidget);
      expect(find.textContaining('★'), findsNothing);
      final actions = t
          .widgetList<StarBridgeMenuAnchor>(find.byType(StarBridgeMenuAnchor))
          .expand((a) => a.entries)
          .where((e) => e.id == 'assign');
      expect(actions, hasLength(2));
      expect(actions.every((a) => a.onActivate != null), true);
    },
  );
}

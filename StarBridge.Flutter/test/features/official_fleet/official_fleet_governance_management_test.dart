import 'package:starbridge_flutter/features/common/organization_member_management_shell.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_writer.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rank_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_audit_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_editor.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_role_dialog.dart';

import '../communities/bridge_communities_test.dart' show CommunityHarness;

import 'official_fleet_governance_test_support.dart';
export 'official_fleet_governance_test_support.dart';

void main() {
  test(
    'port accepts documented bridge shapes with omitted null keys',
    () async {
      final responses = <String, GovernanceRow>{
        'officialFleet.readRankPolicy': sample('cxgov-ranks'),
        'officialFleet.readMemberRoles': memberPage(),
        'officialFleet.readRoleTemplates': templates(),
        'officialFleet.readGovernanceAudit':
            withoutNulls(sample('cxgov-audit')) as GovernanceRow,
      };
      final host = CommunityHarness(
        capabilities: responses.keys.toList(),
        responses: responses,
      );
      addTearDown(host.close);
      final port = BridgeOfficialFleetGovernanceManagement(
        host.adapter,
        const Stream.empty(),
      );
      for (final name in responses.keys) {
        final command = name.substring('officialFleet.'.length);
        await port.read(
          command,
          source,
          command == 'readMemberRoles'
              ? {'targetRef': target}
              : command == 'readRoleTemplates'
              ? {
                  'include': ['policyV2'],
                }
              : command == 'readGovernanceAudit'
              ? {'offset': 0}
              : {},
        );
      }
      expect(
        host.requests.where((r) => r.name == 'account.getCurrent'),
        hasLength(4),
      );
      expect(
        host.requests.where((r) => r.name.startsWith('officialFleet.')),
        hasLength(4),
      );
    },
  );
  test('old Host sends no request', () async {
    final host = CommunityHarness(capabilities: []);
    addTearDown(host.close);
    final port = BridgeOfficialFleetGovernanceManagement(
      host.adapter,
      const Stream.empty(),
    );
    await expectLater(
      port.read('readRankPolicy', source),
      throwsA(isA<CommunityFailure>()),
    );
    expect(host.requests, isEmpty);
  });
  test(
    'serialized write need not echo sourceRef or null revision fields',
    () async {
      final response = <String, Object?>{
        'schemaVersion': 1,
        'state': 'conflict',
        'operationId': 'op-1',
      };
      final host = CommunityHarness(
        capabilities: ['officialFleet.writeRankPolicy'],
        responses: {'officialFleet.writeRankPolicy': response},
      );
      addTearDown(host.close);
      final port = BridgeOfficialFleetGovernanceManagement(
        host.adapter,
        const Stream.empty(),
      );
      expect(
        await port.write('writeRankPolicy', source, {
          'operationId': 'op-1',
          'expectedPolicyRevision': 12,
          'rows': sample('cxgov-ranks')['rows'],
        }),
        'conflict',
      );
      expect(host.requests.last.payload.containsKey('rank'), isFalse);
      expect(host.requests.last.payload.containsKey('roles'), isFalse);
    },
  );
  test(
    'uncertain write retries identical id revision and nested intent',
    () async {
      final port = ManagementFake()
        ..outcomes.addAll([
          'operationOutcomeUnknown',
          'unavailable',
          'duplicate',
        ]);
      addTearDown(port.changes.close);
      var refreshed = 0;
      final writer = FleetGovernanceWriter(port, source, () async {
        ++refreshed;
      });
      addTearDown(writer.dispose);
      final rows = sample('cxgov-ranks')['rows'] as List;
      await writer.submit('writeRankPolicy', {
        'expectedPolicyRevision': 12,
        'rows': rows,
      });
      (rows.first as Map)['rally'] = true;
      await writer.submit('writeRankPolicy', {
        'expectedPolicyRevision': 99,
        'rows': [],
      });
      await writer.submit('writeRankPolicy', {
        'expectedPolicyRevision': 100,
        'rows': [],
      });
      expect(port.writes[0].$1, port.writes[1].$1);
      expect(port.writes[0].$2, port.writes[1].$2);
      expect(port.writes[1].$2, port.writes[2].$2);
      expect(writer.pending, isNull);
      expect(refreshed, 1);
    },
  );
  test(
    'conflict and notAllowed reread; invalidation retires pending intent',
    () async {
      final port = ManagementFake()
        ..outcomes.addAll([
          'conflict',
          'notAllowed',
          'operationOutcomeUnknown',
        ]);
      addTearDown(port.changes.close);
      var reads = 0;
      final writer = FleetGovernanceWriter(port, source, () async {
        ++reads;
      });
      addTearDown(writer.dispose);
      await writer.submit('writeRankPolicy', {});
      await writer.submit('writeRankPolicy', {});
      expect(reads, 2);
      expect(
        port.writes[0].$2['operationId'],
        isNot(port.writes[1].$2['operationId']),
      );
      await writer.submit('writeRankPolicy', {});
      port.changes.add(null);
      expect(writer.pending, isNull);
      expect(writer.retired, isTrue);
    },
  );
  for (final policy in ['allowed', 'denied', 'closed']) {
    for (final delegate in [true, false]) {
      testWidgets(
        'visibility rank=$policy delegate=$delegate audit=$delegate',
        (tester) async {
          final management = ManagementFake();
          addTearDown(management.changes.close);
          management.pages['readRankPolicy'] = {
            ...sample('cxgov-ranks'),
            'write': {
              'state': policy == 'allowed'
                  ? 'allowed'
                  : policy == 'closed'
                  ? 'unavailable'
                  : 'denied',
              'reason': policy == 'closed'
                  ? 'rankPolicyWritesDisabled'
                  : 'notGranted',
            },
          };
          final authority = AuthorityFake(
            management,
            delegate: delegate,
            audit: delegate,
          );
          await pump(
            tester,
            OfficialFleetGovernanceWorkspace(
              port: authority,
              source: source,
              onAuthorityRead: (_) {},
              builder: (panes, accept, unavailable) => Column(
                children: [
                  TextButton(
                    onPressed: () async => accept(await authority.read(source)),
                    child: const Text('读取'),
                  ),
                  for (final pane in panes) ...[
                    Text(pane.id),
                    for (final tab in (pane.builder(
                      (_) async {},
                    ) as OrganizationMemberManagementShell).tabs)
                      Text(tab.id),
                  ],
                ],
              ),
            ),
          );
          await tester.tap(find.text('读取'));
          await tester.pumpAndSettle();
          expect(
            find.text('memberManagement'),
            delegate || policy != 'denied' ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('ranks'),
            policy == 'denied' ? findsNothing : findsOneWidget,
          );
          expect(find.text('roles'), delegate ? findsOneWidget : findsNothing);
          expect(find.text('audit'), delegate ? findsOneWidget : findsNothing);
          expect(management.reads.map((r) => r.$1), ['readRankPolicy']);
        },
      );
    }
  }
  testWidgets('old Host hides all three sections without speculative reads', (
    tester,
  ) async {
    final management = ManagementFake()..commands = {};
    addTearDown(management.changes.close);
    final authority = AuthorityFake(management, delegate: true, audit: true);
    await pump(
      tester,
      OfficialFleetGovernanceWorkspace(
        port: authority,
        source: source,
        onAuthorityRead: (_) {},
        builder: (panes, accept, unavailable) => Column(
          children: [
            TextButton(
              onPressed: () async => accept(await authority.read(source)),
              child: const Text('读取'),
            ),
            for (final pane in panes) Text(pane.id),
          ],
        ),
      ),
    );
    await tester.tap(find.text('读取'));
    await tester.pumpAndSettle();
    expect(find.text('memberManagement'), findsNothing);
    expect(find.text('roles'), findsNothing);
    expect(find.text('audit'), findsNothing);
    expect(management.reads, isEmpty);
  });
  testWidgets(
    'rank table maps stars, saves and discards, root has no checkbox',
    (tester) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      var authorityReads = 0;
      await pump(
        tester,
        OfficialFleetRankSettings(
          port: port,
          source: source,
          initial: sample('cxgov-ranks'),
          onAuthorityRead: () async {
            ++authorityReads;
          },
        ),
      );
      expect(find.text('5★'), findsOneWidget);
      expect(find.text('1★'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('governance-rank-1')),
          matching: find.byType(Checkbox),
        ),
        findsNothing,
      );
      final box = find.byKey(const ValueKey('rank-2-rally'));
      await tester.tap(box);
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-discard')));
      await tester.pump();
      expect(
        tester
            .widget<StarBridgeCheckboxTile>(
              find
                  .ancestor(
                    of: box,
                    matching: find.byType(StarBridgeCheckboxTile),
                  )
                  .first,
            )
            .value,
        isFalse,
      );
      expect(port.writes, isEmpty);
      await tester.tap(box);
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pumpAndSettle();
      expect(port.writes.single.$1, 'writeRankPolicy');
      expect(authorityReads, 1);
      expect(
        (port.writes.single.$2['rows'] as List).first,
        containsPair('rally', true),
      );
      expect(port.reads.single.$1, 'readRankPolicy');
    },
  );
  testWidgets('switch off keeps rank table visible and read-only', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    await pump(
      tester,
      OfficialFleetRankSettings(
        port: port,
        source: source,
        initial: {
          ...sample('cxgov-ranks'),
          'write': {
            'state': 'unavailable',
            'reason': 'rankPolicyWritesDisabled',
          },
        },
        onAuthorityRead: () async {},
      ),
    );
    expect(find.text('星级权限与召集授权暂未开放。'), findsOneWidget);
    expect(
      tester
          .widget<StarBridgeCheckboxTile>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('rank-2-rally')),
                  matching: find.byType(StarBridgeCheckboxTile),
                )
                .first,
          )
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<StarBridgeActionButton>(
            find
                .ancestor(
                  of: find.byKey(const Key('rank-save')),
                  matching: find.byType(StarBridgeActionButton),
                )
                .first,
          )
          .onActivate,
      isNull,
    );
  });
  testWidgets('audit unknown kind is neutral and never exposes raw code', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    port.pages['readGovernanceAudit'] = {
      ...sample('cxgov-audit'),
      'items': <Map<String, Object?>>[
        <String, Object?>{
          ...((sample('cxgov-audit')['items'] as List).first as Map)
              .cast<String, Object?>(),
          'kind': 'new.private.code',
        },
      ],
    };
    await pump(tester, OfficialFleetAuditSettings(port: port, source: source));
    expect(
      find.descendant(
        of: find.byKey(const Key('audit-list')),
        matching: find.textContaining('其他管理操作'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('new.private.code'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('role editor reads only templates', (tester) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    await pump(
      tester,
      OfficialFleetRoleSettings(
        port: port,
        source: source,
        onAuthorityRead: () async {},
      ),
    );
    expect(port.reads.map((r) => r.$1), ['readRoleTemplates']);
    expect(port.queries, isEmpty);
    expect(find.textContaining('不会减少'), findsOneWidget);
    expect(find.text('召集员'), findsWidgets);
  });
  testWidgets('role editor disables rally and describes additive checkboxes', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    port.pages['readRoleTemplates'] = templates(closed: true);
    await pumpDialog(
      tester,
      OfficialFleetRoleEditor(
        port: port,
        source: source,
        page: templates(closed: true),
        onChanged: () async {},
      ),
    );
    expect(find.textContaining('未勾选表示不额外授予'), findsOneWidget);
    expect(
      tester
          .widget<StarBridgeCheckboxTile>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('role-rally.manage')),
                  matching: find.byType(StarBridgeCheckboxTile),
                )
                .first,
          )
          .onChanged,
      isNull,
    );
    expect(
      find.byKey(const ValueKey('role-organization.roles.manage')),
      findsNothing,
    );
    await tester.enterText(find.byKey(const Key('role-name')), '公告员');
    await tester.tap(find.byKey(const ValueKey('role-announcements.manage')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('role-save')));
    await tester.pumpAndSettle();
    expect(port.writes.single.$1, 'manageRoleTemplates');
    expect(port.writes.single.$2['action'], 'create');
    expect(port.writes.single.$2['requestId'], hasLength(32));
  });
  testWidgets(
    'assign reads binding on dialog open and revoke uses grant version',
    (tester) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      var changed = 0;
      final granted = memberPage();
      port.pages['readMemberRoles'] = {...granted, 'grants': []};
      port.onWrite = (command, _) async {
        port.pages['readMemberRoles'] = command == 'assignRole'
            ? granted
            : {...granted, 'grants': []};
        return 'accepted';
      };
      await pumpDialog(
        tester,
        OfficialFleetMemberRoleDialog(
          port: port,
          source: source,
          onAuthorityRead: () async {},
          member: member(),
          roles: governanceRows(templates()['roles']),
          onChanged: (_) async {
            ++changed;
          },
        ),
      );
      expect(port.reads.single.$1, 'readMemberRoles');
      await tester.tap(find.byKey(const ValueKey('assign-option-rally-lead')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-role-assign')));
      await tester.pumpAndSettle();
      final assign = port.writes.single.$2;
      expect(assign['targetRef'], target);
      expect(
        assign['expectedTargetMembershipEpoch'],
        'scm-observed-membership-row-v1:43',
      );
      expect(
        (assign['parts'] as List).single,
        containsPair('rootActivationId', 'activation-example'),
      );
      expect(assign.containsKey('rank'), isFalse);
      await tester.tap(find.byKey(const ValueKey('assign-option-rally-lead')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-role-assign')));
      await tester.pumpAndSettle();
      expect(port.writes.last.$1, 'revokeRole');
      expect(port.writes.last.$2['expectedGrantVersion'], 1);
      expect(changed, 3);
    },
  );
  testWidgets('role permissions and name use separate refreshed CAS intents', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    var authorityReads = 0;
    port.onWrite = (command, fields) async {
      final page = port.pages['readRoleTemplates']!;
      final role = governanceRows(page['roles']).single;
      port.pages['readRoleTemplates'] = {
        ...page,
        'revision': (page['revision'] as int) + 1,
        'editRef': '3' * 32,
        'roles': [
          {
            ...role,
            if (command == 'updateRolePermissions') ...{
              'permissionVersion': 2,
              'permissions': fields['permissions'],
            },
            if (command == 'manageRoleTemplates')
              'metadata': fields['metadata'],
          },
        ],
      };
      return 'accepted';
    };
    await pumpDialog(
      tester,
      OfficialFleetRoleEditor(
        port: port,
        source: source,
        page: templates(),
        role: governanceRows(templates()['roles']).single,
        onChanged: () async {
          ++authorityReads;
        },
      ),
    );
    await tester.enterText(find.byKey(const Key('role-name')), '新名称');
    await tester.tap(find.byKey(const ValueKey('role-announcements.manage')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('role-save')));
    await tester.pumpAndSettle();
    expect(port.writes.map((w) => w.$1), [
      'updateRolePermissions',
      'manageRoleTemplates',
    ]);
    expect(port.writes.last.$2['editRef'], '3' * 32);
    expect(authorityReads, 2);
  });
  testWidgets('member role observations are automatic and bounded to three', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    port.pages['getMembers'] = {
      'members': [
        for (var i = 0; i < 5; i++)
          {'memberRef': '$i' * 64, 'callsign': '成员$i'},
      ],
      'totalPages': 1,
    };
    port.held = Completer<GovernanceRow>();
    await pump(
      tester,
      SizedBox(
        height: 700,
        child: OfficialFleetRoleSettings(
          summary: port,
          showMembers: true,
          port: port,
          source: source,
          onAuthorityRead: () async {},
        ),
      ),
    );
    expect(port.maximum, 3);
    expect(port.inFlight, 3);
    port.held!.complete(memberPage());
    await tester.pumpAndSettle();
    expect(port.inFlight, 0);
    expect(port.reads.where((r) => r.$1 == 'readMemberRoles'), hasLength(5));
  });
  testWidgets('audit continuation carries revision and known kind is Chinese', (
    tester,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    port.pages['readGovernanceAudit'] = {
      ...sample('cxgov-audit'),
      'nextOffset': 20,
    };
    await pump(tester, OfficialFleetAuditSettings(port: port, source: source));
    expect(
      find.descendant(
        of: find.byKey(const Key('audit-list')),
        matching: find.text('撤销成员角色'),
      ),
      findsOneWidget,
    );
    port.pages['readGovernanceAudit'] = {
      ...sample('cxgov-audit'),
      'offset': 20,
    };
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(port.reads.last.$2, {'offset': 20, 'expectedPolicyRevision': 16});
  });
}

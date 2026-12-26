import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_writer.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rank_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_audit_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_role_dialog.dart';

import '../communities/bridge_communities_test.dart' show CommunityHarness;

import 'official_fleet_governance_test_support.dart';

void main() {
  group('review CX-UI-R', () {
    GovernanceRow create() => {
      'editRef': 'e' * 32,
      'action': 'create',
      'metadata': {'displayName': '甲'},
      'permissions': const <Object?>[],
    };

    test('an unknown template write is resolved from its receipt', () async {
      final port = ManagementFake()..outcomes.add('operationOutcomeUnknown');
      addTearDown(port.changes.close);
      final writer = FleetGovernanceWriter(port, source, () async {});
      addTearDown(writer.dispose);
      expect(
        await writer.submit('manageRoleTemplates', create()),
        'operationOutcomeUnknown',
      );
      final id = port.writes.single.$2['requestId'];
      expect(await writer.submit('', {}), 'accepted');
      expect(port.outcomeQueries, [id]);
      expect(port.writes, hasLength(1));
      expect(writer.pending, isNull);
    });

    test('a request the Host never saw is sent again with its id', () async {
      final port = ManagementFake()
        ..outcomes.add('operationOutcomeUnknown')
        ..templateOutcome = governanceOutcomeNotFound;
      addTearDown(port.changes.close);
      final writer = FleetGovernanceWriter(port, source, () async {});
      addTearDown(writer.dispose);
      await writer.submit('manageRoleTemplates', create());
      expect(await writer.submit('', {}), 'accepted');
      expect(port.writes, hasLength(2));
      expect(port.writes[1].$2['requestId'], port.writes[0].$2['requestId']);
    });

    test('other commands retry the same write and never ask', () async {
      final port = ManagementFake()..outcomes.add('operationOutcomeUnknown');
      addTearDown(port.changes.close);
      final writer = FleetGovernanceWriter(port, source, () async {});
      addTearDown(writer.dispose);
      await writer.submit('revokeRole', {'grantId': 'g'});
      await writer.submit('', {});
      expect(port.outcomeQueries, isEmpty);
      expect(
        port.writes[1].$2['operationId'],
        port.writes[0].$2['operationId'],
      );
    });

    for (final (name, row, expected) in <(String, GovernanceRow, String)>[
      (
        'accepted',
        {'status': 'accepted', 'revision': 9, 'sourceRef': source},
        'accepted',
      ),
      (
        'refused',
        {'status': 'rejected', 'error': 'notAllowed', 'sourceRef': source},
        'notAllowed',
      ),
      (
        'still unknown',
        {'status': 'unknown', 'error': 'outcomeUnknown', 'sourceRef': source},
        'operationOutcomeUnknown',
      ),
      (
        'another fleet',
        {'status': 'accepted', 'revision': 9, 'sourceRef': 'officialFleet:8'},
        'operationOutcomeUnknown',
      ),
      (
        'never recorded',
        {'status': 'unknown', 'error': 'notFound'},
        governanceOutcomeNotFound,
      ),
    ]) {
      test('the receipt query reads $name', () async {
        const name = 'officialFleet.readRoleTemplateOutcome';
        final id = 'c' * 32;
        final host = CommunityHarness(
          capabilities: const [name],
          responses: {
            name: {
              'schemaVersion': 1,
              'kind': 'query',
              'requestId': id,
              ...row,
            },
          },
        );
        addTearDown(host.close);
        final port = BridgeOfficialFleetGovernanceManagement(
          host.adapter,
          const Stream.empty(),
        );
        expect(await port.roleTemplateOutcome(source, id), expected);
        final sent = host.requests.firstWhere((r) => r.name == name).payload;
        expect(sent, {'schemaVersion': 1, 'kind': 'query', 'requestId': id});
      });
    }

    testWidgets('a failed read keeps a star table holding an unknown write', (
      tester,
    ) async {
      final management = ManagementFake()
        ..outcomes.add('operationOutcomeUnknown');
      addTearDown(management.changes.close);
      management.pages['readRankPolicy'] = {
        ...sample('cxgov-ranks'),
        'write': {'state': 'allowed', 'reason': 'explicitRootControl'},
      };
      final authority = AuthorityFake(management, delegate: true, audit: true);
      await pump(
        tester,
        OfficialFleetGovernanceWorkspace(
          port: authority,
          source: source,
          onAuthorityRead: (_) {},
          builder: (panes, accept, unavailable) => Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () async => accept(await authority.read(source)),
                  child: const Text('读取'),
                ),
                TextButton(
                  onPressed: () => unavailable('unavailable'),
                  child: const Text('失败'),
                ),
                for (final pane in panes)
                  if (pane.id == 'memberManagement')
                    SizedBox(height: 970, child: pane.builder((_) async {})),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-mgmt-tab-audit')));
      await tester.pumpAndSettle();
      expect(find.text('操作记录'), findsOneWidget);
      expect(find.text('查看舰队的管理操作。'), findsOneWidget);
      await tester.tap(find.byKey(const Key('member-mgmt-tab-ranks')));
      await tester.pumpAndSettle();
      expect(find.text('星级权限'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rank-2-announcements')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pumpAndSettle();
      final id = management.writes.single.$2['operationId'];

      management.readError = const CommunityFailure('unavailable');
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('失败'));
      await tester.pumpAndSettle();
      management.readError = null;

      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pumpAndSettle();
      expect(management.writes, hasLength(2));
      expect(management.writes.last.$2['operationId'], id);
    });

    testWidgets('closing the switch turns an edited star table read-only', (
      tester,
    ) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      GovernanceRow page(String state, String reason) => {
        ...sample('cxgov-ranks'),
        'write': {'state': state, 'reason': reason},
      };
      late StateSetter update;
      var current = page('allowed', 'explicitRootControl');
      await pump(
        tester,
        StatefulBuilder(
          builder: (_, set) {
            update = set;
            return OfficialFleetRankSettings(
              port: port,
              source: source,
              initial: current,
              onAuthorityRead: () async {},
            );
          },
        ),
      );
      const box = ValueKey('rank-2-announcements');
      final before = tester.widget<Checkbox>(find.byKey(box)).value;
      await tester.tap(find.byKey(box));
      await tester.pump();
      update(() => current = page('unavailable', 'rankPolicyWritesDisabled'));
      await tester.pumpAndSettle();
      final after = tester.widget<Checkbox>(find.byKey(box));
      expect(after.onChanged, isNull);
      expect(after.value, before);
      expect(find.text('星级权限与召集授权暂未开放。'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('rank-save')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('an edit survives a new read while saving stays open', (
      tester,
    ) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      GovernanceRow page() => {
        ...sample('cxgov-ranks'),
        'write': {'state': 'allowed', 'reason': 'explicitRootControl'},
      };
      late StateSetter update;
      var current = page();
      await pump(
        tester,
        StatefulBuilder(
          builder: (_, set) {
            update = set;
            return OfficialFleetRankSettings(
              port: port,
              source: source,
              initial: current,
              onAuthorityRead: () async {},
            );
          },
        ),
      );
      const box = ValueKey('rank-2-announcements');
      final before = tester.widget<Checkbox>(find.byKey(box)).value;
      await tester.tap(find.byKey(box));
      await tester.pump();
      update(() => current = page());
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byKey(box)).value, isNot(before));
    });

    testWidgets('a refused audit read asks the section to decide again', (
      tester,
    ) async {
      final port = ManagementFake()
        ..readError = const CommunityFailure('notAllowed');
      addTearDown(port.changes.close);
      var asked = 0;
      await pump(
        tester,
        OfficialFleetAuditSettings(
          port: port,
          source: source,
          onAuthorityRead: () async => ++asked,
        ),
      );
      expect(asked, 1);
    });

    testWidgets('a refused role read asks the section to decide again', (
      tester,
    ) async {
      final port = ManagementFake()
        ..readError = const CommunityFailure('notAllowed');
      addTearDown(port.changes.close);
      var asked = 0;
      await pump(
        tester,
        OfficialFleetRoleSettings(
          port: port,
          source: source,
          onAuthorityRead: () async => ++asked,
        ),
      );
      expect(asked, 1);
    });

    testWidgets('a conflict rereads the role so the next try can succeed', (
      tester,
    ) async {
      final port = ManagementFake()..outcomes.add('conflict');
      addTearDown(port.changes.close);
      final moved = templates();
      (moved['roles'] as List).first['permissionVersion'] = 2;
      port.pages['readRoleTemplates'] = moved;
      final read = <(Object?, GovernanceRow?)>[];
      port.pages['readMemberRoles'] = {
        ...port.pages['readMemberRoles']!,
        'grants': [],
      };
      await pumpDialog(
        tester,
        OfficialFleetMemberRoleDialog(
          port: port,
          source: source,
          onAuthorityRead: () async {},
          member: member(),
          roles: governanceRows(templates()['roles']),
          onChanged: (_) async {},
          onRoleRead: (key, role) => read.add((key, role)),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('assign-option-rally-lead')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-role-assign')));
      await tester.pumpAndSettle();
      expect(port.writes.single.$2['expectedRolePermissionVersion'], 1);
      expect(read.single.$2!['permissionVersion'], 2);
      await tester.tap(find.byKey(const Key('member-role-assign')));
      await tester.pumpAndSettle();
      expect(port.writes.last.$2['expectedRolePermissionVersion'], 2);
    });

    testWidgets('an unknown write does not lock the dialog', (tester) async {
      final port = ManagementFake()..outcomes.add('operationOutcomeUnknown');
      addTearDown(port.changes.close);
      port.pages['readMemberRoles'] = {
        ...port.pages['readMemberRoles']!,
        'grants': [],
      };
      await pumpDialog(
        tester,
        OfficialFleetMemberRoleDialog(
          port: port,
          source: source,
          onAuthorityRead: () async {},
          member: member(),
          roles: governanceRows(templates()['roles']),
          onChanged: (_) async {},
        ),
      );
      await tester.tap(find.byKey(const ValueKey('assign-option-rally-lead')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-role-assign')));
      await tester.pumpAndSettle();
      expect(find.text('重试原操作'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('closing on an unknown create keeps the same operation', (
      tester,
    ) async {
      final port = ManagementFake()..outcomes.add('operationOutcomeUnknown');
      addTearDown(port.changes.close);
      await pump(
        tester,
        OfficialFleetRoleSettings(
          port: port,
          source: source,
          onAuthorityRead: () async {},
        ),
      );
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('role-name')), '甲');
      await tester.tap(find.byKey(const ValueKey('role-audit.view')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      final id = port.writes.single.$2['requestId'];
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      expect(find.text('重试原操作'), findsOneWidget);
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      expect(port.outcomeQueries, [id]);
      expect(port.writes, hasLength(1));
    });

    testWidgets('a failed refresh keeps a role section holding a write', (
      tester,
    ) async {
      final management = ManagementFake()
        ..outcomes.add('operationOutcomeUnknown');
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
              TextButton(
                onPressed: () => unavailable('unavailable'),
                child: const Text('失败'),
              ),
              for (final pane in panes)
                if (pane.id == 'memberManagement')
                  SizedBox(height: 970, child: pane.builder((_) async {})),
            ],
          ),
        ),
      );
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-mgmt-tab-roles')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('role-name')), '甲');
      await tester.tap(find.byKey(const ValueKey('role-audit.view')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      final id = management.writes.single.$2['requestId'];
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('失败'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      expect(management.outcomeQueries, [id]);
      expect(management.writes, hasLength(1));
    });

    testWidgets('failed reads keep an unsaved star table edit', (tester) async {
      final management = ManagementFake();
      addTearDown(management.changes.close);
      management.pages['readRankPolicy'] = {
        ...sample('cxgov-ranks'),
        'write': {'state': 'allowed', 'reason': 'explicitRootControl'},
      };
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
              TextButton(
                onPressed: () => unavailable('unavailable'),
                child: const Text('失败'),
              ),
              for (final pane in panes)
                if (pane.id == 'memberManagement')
                  SizedBox(height: 970, child: pane.builder((_) async {})),
            ],
          ),
        ),
      );
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-mgmt-tab-ranks')));
      await tester.pumpAndSettle();
      const box = ValueKey('rank-2-announcements');
      final before = tester.widget<Checkbox>(find.byKey(box)).value;
      await tester.tap(find.byKey(box));
      await tester.pump();
      await tester.tap(find.text('失败'));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byKey(box)).value, isNot(before));
    });

    testWidgets('a held write settling reads authority once more, no loop', (
      tester,
    ) async {
      final management = ManagementFake()
        ..outcomes.add('operationOutcomeUnknown');
      addTearDown(management.changes.close);
      management.pages['readRankPolicy'] = {
        ...sample('cxgov-ranks'),
        'write': {'state': 'allowed', 'reason': 'explicitRootControl'},
      };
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
              TextButton(
                onPressed: () => unavailable('unavailable'),
                child: const Text('失败'),
              ),
              for (final pane in panes)
                if (pane.id == 'memberManagement')
                  SizedBox(height: 970, child: pane.builder((_) async {})),
            ],
          ),
        ),
      );
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-mgmt-tab-ranks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rank-2-announcements')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('失败'));
      await tester.pumpAndSettle();
      final ranksBefore = management.reads
          .where((r) => r.$1 == 'readRankPolicy')
          .length;
      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rank-save')), findsOneWidget);
      final ranksAfter = management.reads
          .where((r) => r.$1 == 'readRankPolicy')
          .length;
      // The write's own reload, then the one read after it settled, then stop.
      expect(ranksAfter - ranksBefore, lessThanOrEqualTo(3));
    });

    testWidgets('a denied page read clears even with a write held', (
      tester,
    ) async {
      final management = ManagementFake()
        ..outcomes.add('operationOutcomeUnknown');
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
              TextButton(
                onPressed: () => unavailable('notAllowed'),
                child: const Text('拒绝'),
              ),
              for (final pane in panes)
                if (pane.id == 'memberManagement')
                  SizedBox(height: 970, child: pane.builder((_) async {})),
            ],
          ),
        ),
      );
      await tester.tap(find.text('读取'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member-mgmt-tab-roles')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('role-name')), '甲');
      await tester.tap(find.byKey(const ValueKey('role-audit.view')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.text('新建角色'), findsOneWidget);
      await tester.tap(find.text('拒绝'));
      await tester.pumpAndSettle();
      expect(find.text('新建角色'), findsNothing);
    });

    testWidgets('a confirmed write leaves nothing behind to retry', (
      tester,
    ) async {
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
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('role-name')), '甲');
      await tester.tap(find.byKey(const ValueKey('role-audit.view')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建角色'));
      await tester.pumpAndSettle();
      expect(find.text('重试原操作'), findsNothing);
      expect(find.byKey(const Key('role-save')), findsNothing);
    });

    testWidgets('a failed read drops the member roles shown before', (
      tester,
    ) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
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
      expect(find.textContaining('召集员'), findsWidgets);
      port.readError = const CommunityFailure('notAllowed');
      await tester.tap(find.byKey(const Key('fleet-management-search-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('召集员'), findsNothing);
      expect(find.text('读取失败'), findsWidgets);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/features/communities/community_member_role_port.dart';
import 'package:starbridge_flutter/features/communities/community_member_batch.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart'
    show CommunityFailure;
import 'package:starbridge_flutter/features/communities/community_management_directory.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';
import '../communities/community_workspace_test.dart' show workspacePayload;
import '../communities/community_member_role_test.dart' show MemberRoleFake;

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/member_batch_bar.dart';
import 'package:starbridge_flutter/features/common/member_batch_controller.dart';

class _LostAccess extends MemberRoleFake {
  _LostAccess(this.code);
  final String code;
  int deniedReads = 0;

  @override
  Future<CommunityMemberRole> readMemberRole({
    String? targetRef,
    String? memberRef,
    String? editRef,
  }) async {
    if (writes > 0) {
      deniedReads++;
      throw CommunityFailure(code);
    }
    return super.readMemberRole(
      targetRef: targetRef,
      memberRef: memberRef,
      editRef: editRef,
    );
  }
}

void main() {
  for (final code in ['notAllowed', 'identityUnavailable', 'refreshRequired']) {
    testWidgets('accepted community write followed by $code stays pending', (
      t,
    ) async {
      final port = _LostAccess(code);
      addTearDown(port.changes.close);
      final data = workspacePayload();
      (data['members'] as List).first['isSelf'] = false;
      (data['access'] as Map)['isOwner'] = true;
      final page = CommunityWorkspace.parse(data);
      port.reader = (_, _, _) async => page;
      final member = page.members.first;
      final ref = member.memberRef;
      await pump(t, const SizedBox(key: Key('anchor')));
      final context = t.element(find.byKey(const Key('anchor')));
      final plan = communityBatchPlan(
        context,
        port,
        page.targetRef,
        {ref: member},
        false,
        (m) => communityManagementLock(context, m, true),
        {},
        () async {},
      );
      addTearDown(plan.dispose!);
      await plan.prepare!(ref, () => true);
      final batch = MemberBatchController();
      addTearDown(batch.dispose);
      await batch.start(
        plan.names,
        plan.locked,
        (id, active) => plan.write(id, {'custom_navigation'}, active),
      );
      expect(port.writes, 1);
      expect(port.deniedReads, 1);
      expect(batch.refs(BatchStatus.pending), {ref});
      expect(
        batch.results[ref]!.receipts['custom_navigation']!.status,
        BatchStatus.pending,
      );
      expect(batch.retryable, isEmpty);
    });
  }

  for (final fleet in [true, false]) {
    testWidgets('summary matches nonempty groups, fleet: $fleet', (t) async {
      final batch = MemberBatchController();
      addTearDown(batch.dispose);
      await batch.start(
        {'a': '成员甲', 'b': '成员乙', 'c': '成员丙', 'd': '成员丁'},
        {'c': '不可编辑'},
        (ref, _) async => batchResult(
          ref == 'b' ? BatchStatus.reconfirm : BatchStatus.partial,
        ),
      );
      await pump(
        t,
        SizedBox(
          width: 760,
          height: 680,
          child: Stack(
            children: [
              MemberBatchPanel(
                batch: batch,
                plan: null,
                secondary: false,
                fleet: fleet,
                close: () {},
                active: () => true,
              ),
            ],
          ),
        ),
      );
      expect(find.text('部分成功 2 · 待重新确认 1 · 已跳过 1'), findsOneWidget);
      for (final group in ['部分成功 2', '待重新确认 1', '已跳过 1']) {
        expect(find.text(group), findsOneWidget);
      }

      await batch.start(
        {'a': '成员甲'},
        {},
        (_, _) async => batchResult(BatchStatus.pending),
      );
      await t.pump();
      expect(find.text('回执未定 1'), findsOneWidget);
      expect(find.text('成员甲'), findsOneWidget);

      await batch.start(
        {'a': '成员甲', 'b': '成员乙'},
        {},
        (_, _) async => batchResult(BatchStatus.success),
      );
      await t.pump();
      expect(find.text('成功 2'), findsOneWidget);
      for (final name in ['成员甲', '成员乙']) {
        expect(find.text(name), findsNothing);
      }
    });
  }
  testWidgets(
    'leaving the tab keeps unsent names and no worker resumes on return',
    (t) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      final gate = Completer<String>();
      port.pages['getMembers']!['members'] = [
        for (int i = 0; i < 5; i++)
          {
            'officialFleetRoleEditable': true,
            'memberRef': 'm$i',
            'callsign': '成员$i',
          },
      ];
      port.onWrite = (_, _) => gate.future;
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      await pump(
        t,
        ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (_, value, child) =>
              TickerMode(enabled: value, child: child!),
          child: SizedBox(
            height: 680,
            width: 760,
            child: OfficialFleetRoleSettings(
              port: port,
              source: source,
              summary: port,
              showMembers: true,
              onAuthorityRead: () async {},
            ),
          ),
        ),
      );
      for (final name in [
        for (int i = 0; i < 5; i++) '成员$i',
        '批量操作',
        '批量设置角色',
        '召集员',
        '确认',
      ]) {
        await t.tap(find.text(name).last);
        await t.pumpAndSettle();
      }
      expect(port.writes.length, 3);
      enabled.value = false;
      await t.pumpAndSettle();
      gate.complete('accepted');
      await t.pumpAndSettle();
      enabled.value = true;
      await t.pumpAndSettle();
      expect(find.text('未发送 2'), findsOneWidget);
      expect(find.text('成员4'), findsWidgets);
      expect(port.writes.length, 3);
    },
  );
  testWidgets(
    'fleet selection skips self and preserves unknown writer for explicit retry',
    (t) async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      port.pages['readMemberRoles']!['grants'] = [];
      (port.pages['getMembers']!['members'] as List)
              .first['officialFleetRoleEditable'] =
          true;
      port.outcomes.add('operationOutcomeUnknown');
      await pump(
        t,
        SizedBox(
          height: 660,
          width: 760,
          child: OfficialFleetRoleSettings(
            port: port,
            source: source,
            summary: port,
            showMembers: true,
            onAuthorityRead: () async {},
          ),
        ),
      );
      for (final name in ['成员甲', '本人', '批量操作', '批量设置角色']) {
        await t.tap(find.text(name).first);
        await t.pumpAndSettle();
      }
      expect(find.textContaining('不能对自己'), findsOneWidget);
      await t.tap(find.text('召集员').last);
      await t.pumpAndSettle();
      await t.tap(find.text('确认'));
      await t.pumpAndSettle();
      expect(port.writes.single.$1, 'assignRole');
      expect(
        port.writes.single.$2.keys,
        containsAll([
          'operationId',
          'expectedTargetMembershipEpoch',
          'expectedPolicyRevision',
          'expectedRolePermissionVersion',
        ]),
      );
      expect(find.text('回执未定 1 · 已跳过 1'), findsOneWidget);
      expect(find.text('重试失败的'), findsNothing);
      await t.tap(find.text('完成'));
      await t.pumpAndSettle();
      expect(port.writes.length, 1);
    },
  );
  testWidgets(
    'community preflight skips owner and self, uses role key, reads uncertain result without resending',
    (t) async {
      final port = MemberRoleFake()
        ..outcome = const CommunityMemberRoleOutcome('unknown');
      addTearDown(port.changes.close);
      final row =
          (workspacePayload()['members'] as List).first as Map<String, Object?>;
      final people = {
        for (final key in ['b', 'c', 'd'])
          key * 32: CommunityWorkspaceMember.parse({
            ...row,
            'memberRef': key * 32,
            'isOwner': key == 'c',
            'isSelf': key == 'd',
          }),
      };
      port.reader = (target, query, offset) async {
        final data = workspacePayload(target: target, query: query);
        (data['members'] as List).first['isSelf'] = false;
        (data['access'] as Map)['isOwner'] = true;
        return CommunityWorkspace.parse(data);
      };
      final pending = <(String, bool)>{};
      await pump(t, const SizedBox(key: Key('anchor')));
      final context = t.element(find.byKey(const Key('anchor')));
      final plan = communityBatchPlan(
        context,
        port,
        'a' * 32,
        people,
        false,
        (m) => communityManagementLock(context, m, true),
        pending,
        () async {},
      );
      addTearDown(plan.dispose!);
      expect(plan.locked['c' * 32], contains('会长'));
      expect(plan.locked['d' * 32], contains('自己'));
      await plan.prepare!('b' * 32, () => true);
      expect(plan.options.keys, ['custom_navigation']);
      for (int i = 0; i < 2; i++) {
        final outcome = await plan.write(
          'b' * 32,
          plan.options.keys.toSet(),
          () => true,
        );
        expect(outcome.status, BatchStatus.pending);
        expect(
          outcome.receipts['custom_navigation']?.status,
          BatchStatus.pending,
        );
      }
      expect(port.writes, 1);
      expect(port.reads, 3);
      pending.clear();
      port.reader = (target, query, offset) async {
        final data = workspacePayload(target: target, query: query);
        (data['members'] as List).first['joinedAt'] = '2026-10-01T12:00:00Z';
        return CommunityWorkspace.parse(data);
      };
      final changed = await plan.write(
        'b' * 32,
        plan.options.keys.toSet(),
        () => true,
      );
      expect(changed.status, BatchStatus.skipped);
      expect(changed.reason, contains('身份'));
      expect(port.writes, 1);
    },
  );
  test('three workers, locked names and failed-only retry preserve pending receipts', () async {
    final c = MemberBatchController();
    addTearDown(c.dispose);
    int count = 0, peak = 0;
    final sent = <String>[];
    await c.start(
      {for (int i = 0; i < 10; i++) '$i': '成员$i'},
      {'0': '会长', '1': '自己'},
      (ref, active) async {
        count++;
        if (peak < count) peak = count;
        sent.add(ref);
        await Future<void>.delayed(Duration.zero);
        count--;
        if (ref == '2') return batchResult(BatchStatus.failure, '拒绝');
        if (ref == '3') return batchResult(BatchStatus.pending);
        return batchResult(BatchStatus.success);
      },
    );
    expect(peak, 3);
    expect(c.refs(BatchStatus.skipped), {'0', '1'});
    expect(c.results['0']!.reason, '会长');
    expect(c.results['1']!.reason, '自己');
    expect(c.names['2'], '成员2');
    expect(c.results['2']!.reason, '拒绝');
    expect(sent.length, 8);
    sent.clear();
    await c.retry((ref, active) async {
      sent.add(ref);
      return batchResult(BatchStatus.success);
    });
    expect(sent, ['2']);
    expect(c.refs(BatchStatus.pending), {'3'});
    expect(c.refs(BatchStatus.success).length, 7);
  });
  test(
    'leaving preserves unsent members and lets issued writes finish',
    () async {
      final c = MemberBatchController();
      addTearDown(c.dispose);
      final gate = Completer<void>();
      final issued = <String>[];
      final task = c.start({for (int i = 0; i < 8; i++) '$i': '成员$i'}, {}, (
        ref,
        active,
      ) async {
        issued.add(ref);
        await gate.future;
        return batchResult(BatchStatus.success);
      });
      c.stop();
      gate.complete();
      await task;
      expect(issued.length, 3);
      expect(c.refs(BatchStatus.unsent), {'3', '4', '5', '6', '7'});
    },
  );
}

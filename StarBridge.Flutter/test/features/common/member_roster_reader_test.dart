import 'package:starbridge_flutter/features/common/member_filter_dialog.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_flutter/shared/visible_surface.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/member_roster_reader.dart';
import 'package:starbridge_flutter/features/common/member_filters.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_management_directory.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/communities/community_management_directory.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';
import '../communities/community_workspace_test.dart' show workspacePayload;

class _Fleet extends ManagementFake {
  Completer<void>? pause;
  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery query,
  ) async {
    if (query.pageSize == 100 && pause != null) await pause!.future;
    final start = (query.pageNumber - 1) * query.pageSize;
    pages['getMembers'] = {
      'members': [
        for (int i = start; i < start + query.pageSize && i < 1286; i++)
          {'memberRef': 'm$i', 'callsign': '成员$i'},
      ],
    };
    final result = await super.readSummaryPage(query);
    return OfficialFleetMemberDirectorySnapshot.available(
      query: query,
      members: result.members,
      totalCount: 1286,
      totalPages: (1286 / query.pageSize).ceil(),
      onlineCount: null,
      inGameCount: null,
    );
  }
}

class _Community implements CommunityWorkspacePort {
  int? loseAt;
  final calls = <int>[];
  @override
  Future<CommunityWorkspace> readWorkspace(
    String targetRef,
    String query,
    int offset,
  ) async {
    calls.add(offset);
    final data = workspacePayload(target: targetRef, query: query);
    final row = (data['members'] as List).first as Map<String, Object?>;
    return CommunityWorkspace.parse({
      ...data,
      'access': {...data['access'] as Map, 'isOwner': offset != loseAt},
      'offset': offset,
      'totalCount': 1286,
      'matchedCount': 1286,
      'next': offset + 20 < 1286 ? offset + 20 : null,
      'members': [
        for (int i = offset; i < offset + 20 && i < 1286; i++)
          {
            ...row,
            'memberRef': i.toRadixString(16).padLeft(32, '0'),
            'isSelf': false,
          },
      ],
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('page five total increases, retry starts over', (t) async {
    final calls = <int>[];
    final reader = MemberRosterReader<int>(
      2,
      (offset) async {
        calls.add(offset);
        final total = calls.length >= 5 ? 11 : 10;
        return (
          members: [for (var i = offset; i < offset + 2 && i < total; i++) i],
          total: total,
          next: offset + 2 < total ? offset + 2 : null,
        );
      },
      (m) => '$m',
      () {},
    );
    await reader.start();
    expect(reader.failedPage, 5);
    await pump(
      t,
      MemberFilterControls<int>(
        reader: reader,
        facts: (m) => MemberFacts('$m', '$m'),
        filters: MemberFilters(),
        fleet: true,
        apply: (_) {},
        matches: 0,
      ),
    );
    expect(find.text('名单有变化，需要重新读取'), findsOneWidget);
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(calls, [0, 2, 4, 6, 8, 0, 2, 4, 6, 8, 10]);
    expect(reader.complete, true);
    expect(reader.items.length, 11);
    expect(reader.total, 11);
    expect(reader.rosterChanged, false);
  });
  for (final action in ['window', 'tab', 'source', 'dispose']) {
    testWidgets('visible surface and delayed summary after $action', (t) async {
      final port = _Fleet()..pause = Completer<void>();
      addTearDown(port.changes.close);
      final visible = ValueNotifier(true);
      final state = ValueNotifier('current');
      addTearDown(state.dispose);
      addTearDown(visible.dispose);
      await pump(
        t,
        VisibleSurfaceScope(
          visible: visible,
          child: ValueListenableBuilder<String>(
            valueListenable: state,
            builder: (_, mode, child) => mode == 'dispose'
                ? const SizedBox.shrink()
                : TickerMode(
                    enabled: mode != 'tab',
                    child: SizedBox(
                      height: 620,
                      width: 720,
                      child: OfficialFleetRoleSettings(
                        key: ValueKey(mode == 'source'),
                        port: port,
                        summary: port,
                        source: mode == 'source' ? 'new' : source,
                        showMembers: true,
                        onAuthorityRead: () async {},
                      ),
                    ),
                  ),
          ),
        ),
      );
      await t.tap(find.text('全队排序'));
      await t.pump();
      if (action == 'window') {
        visible.value = false;
      } else {
        state.value = action;
      }
      await t.pumpAndSettle();
      port.pause!.complete();
      await t.pumpAndSettle();
      int requests() => port.queries.where((q) => q.pageSize == 100).length;
      expect(requests(), 1);
      visible.value = true;
      if (action == 'tab') state.value = 'current';
      await t.pumpAndSettle();
      expect(requests(), action == 'window' ? 13 : 1);
      expect(t.takeException(), isNull);
    });
  }
  test(
    'ordinary load is lazy, 1286 fleet members use 13 summary pages',
    () async {
      final port = _Fleet();
      final d = FleetManagementDirectory(port, port, source, () async {})
        ..describe = (m) => MemberFacts(m.memberRef, m.callsign);
      addTearDown(port.changes.close);
      addTearDown(d.dispose);
      await d.load();
      expect(port.queries.single.pageSize, 25);
      expect(d.roster!.started, false);
      port.queries.clear();
      await d.roster!.start();
      expect(port.queries.length, 13);
      expect(
        port.queries.every(
          (q) =>
              q.search.isEmpty &&
              q.filter == OfficialFleetMemberFilter.all &&
              q.pageSize == 100,
        ),
        true,
      );
      expect(d.roster!.complete, true);
      expect(d.matches, 1286);
      await d.load(pageSize: 100);
      await d.load(number: 13);
      expect(d.members.length, 86);
      expect(port.queries.length, 13);
      await Future<void>.delayed(Duration.zero);
      expect(port.maximum, lessThanOrEqualTo(3));
    },
  );
  test(
    'access loss on second community page invalidates rows and selection',
    () async {
      final port = _Community()..loseAt = 20;
      final d = CommunityManagementPages(port, 'a' * 32)
        ..describe = (m) => MemberFacts(m.memberRef, m.displayName);
      addTearDown(d.dispose);
      await d.roster!.start();
      expect(d.available, false);
      expect(d.roster!.items, isEmpty);
      expect(d.members, isEmpty);
      expect(port.calls, [0, 20]);
    },
  );
  test('1286 community members follow 65 offsets', () async {
    final port = _Community();
    final d = CommunityManagementPages(port, 'a' * 32)
      ..describe = (m) => MemberFacts(m.memberRef, m.displayName);
    addTearDown(d.dispose);
    expect(port.calls, isEmpty);
    await d.roster!.start();
    expect(port.calls, List.generate(65, (i) => i * 20));
    expect(d.matches, 1286);
    expect(d.roster!.complete, true);
  });
  test(
    'failed page only, duplicate refs and total drift never complete',
    () async {
      final calls = <int>[];
      final reader = MemberRosterReader<int>(
        2,
        (offset) async {
          calls.add(offset);
          if (calls.length == 2) throw const FormatException();
          return (
            members: offset == 0
                ? [1, 2]
                : calls.length == 3
                ? [2, 3]
                : [3, 4],
            total: calls.length == 4 ? 5 : 4,
            next: offset == 0 ? 2 : null,
          );
        },
        (m) => '$m',
        () {},
      );
      await reader.start();
      expect(reader.failedPage, 2);
      expect(reader.items.length, 2);
      await reader.retry();
      expect(reader.items.length, 2);
      expect(reader.rosterChanged, true);
      expect(reader.complete, false);
      await reader.retry();
      expect(reader.complete, false);
      await reader.retry();
      expect(reader.complete, true);
      expect(calls, [0, 2, 2, 0, 2, 0, 2]);
    },
  );
  for (final stop in ['hide', 'tab', 'organization', 'dispose']) {
    test('late response after $stop', () async {
      final gate = Completer<void>();
      final calls = <int>[];
      final r = MemberRosterReader<int>(
        1,
        (offset) async {
          calls.add(offset);
          if (offset == 0) await gate.future;
          return (members: [offset], total: 2, next: offset == 0 ? 1 : null);
        },
        (m) => '$m',
        () {},
      );
      final task = r.start();
      r.visibility(false);
      if (stop != 'hide') r.clear();
      gate.complete();
      await task;
      expect(calls, [0]);
      expect(r.items, isEmpty);
      r.visibility(true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, stop == 'hide' ? [0, 1] : [0]);
      expect(r.complete, stop == 'hide');
    });
  }
}

import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_members_adapter.dart';

import 'official_fleet_runtime_members_test.dart'
    as fixture
    show runtimePage, member, query;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:starbridge_flutter/features/official_fleet/official_fleet_management_directory.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_compact_select.dart';

import 'official_fleet_governance_test_support.dart';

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
  test('summary parser retains official rank and explicit edit refusal', () {
    final page = fixture.runtimePage();
    fixture.member(page).addAll(<String, Object>{
      'organizationRank': '勘探主管',
      'officialRankName': '领航员',
      'officialFleetRoleEditable': false,
      'officialFleetRoleEditReason': 'rankInsufficient',
    });
    final row = parseOfficialFleetMembers(
      page,
      fixture.query,
      runtime: true,
    ).members.single;
    expect(row.officialRankName, '勘探主管');
    expect(row.officialFleetRoleEditable, isFalse);
    expect(row.officialFleetRoleEditReason, 'rankInsufficient');
  });
  test(
    'three physical workers, obsolete replies ignored and fourth member read',
    () async {
      final port = ManagementFake();
      addTearDown(port.changes.close);
      final d = FleetManagementDirectory(port, port, source, () async {});
      addTearDown(d.dispose);
      void rows(String prefix) {
        port.pages['getMembers'] = {
          'members': [
            for (int i = 0; i < 5; i++)
              {'memberRef': '$prefix$i', 'callsign': '成员$i'},
          ],
          'totalPages': 9,
        };
      }

      rows('a');
      final held = Completer<GovernanceRow>();
      port.held = held;
      await d.load();
      expect(port.inFlight, 3);
      rows('b');
      await d.load(number: 2);
      rows('c');
      await d.load(query: ' 新 ');
      expect(port.maximum, 3);
      held.complete(memberPage());
      await Future<void>.delayed(Duration.zero);
      expect(d.observed.keys, unorderedEquals(['c0', 'c1', 'c2', 'c3', 'c4']));
      expect(port.maximum, 3);
      expect(port.reads.length, 8);
      expect(port.queries.last.search, '新');
      expect(port.queries.last.pageNumber, 1);
    },
  );
  _windowsTest('summary page sizes, jump, search and unavailable capability', (
    t,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    port.pages['getMembers']!['totalPages'] = 8;
    Widget view(bool available) => SizedBox(
      height: 700,
      child: OfficialFleetRoleSettings(
        key: ValueKey(available),
        port: port,
        source: source,
        summary: available ? port : null,
        showMembers: true,
        onAuthorityRead: () async {},
      ),
    );
    await pump(t, view(false));
    expect(find.text('成员名单暂不可用'), findsOneWidget);
    await pump(t, view(true));
    expect(port.queries.single.pageSize, 25);
    for (final size in [50, 100, 25]) {
      await t.tap(find.byKey(const Key('fleet-management-page-size')));
      await t.pumpAndSettle();
      await t.tap(find.text('$size').last);
      await t.pumpAndSettle();
      expect(port.queries.last.pageSize, size);
    }
    expect(find.byType(StarBridgeCompactSelect<int>), findsOneWidget);
    await t.tap(find.byKey(const Key('fleet-management-jump')));
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const Key('fleet-management-jump-input')),
      '3',
    );
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(port.queries.last.pageNumber, 3);
    await t.enterText(find.byKey(const Key('fleet-management-search')), ' 成员 ');
    await t.tap(find.byKey(const Key('fleet-management-search-submit')));
    await t.pumpAndSettle();
    expect(port.queries.last.search, '成员');
    await t.enterText(find.byKey(const Key('fleet-management-search')), '舰队');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(port.queries.last.search, '舰队');
    expect(port.queries.last.pageNumber, 1);
    expect(port.reads.any((r) => r.$1 == 'getMembers'), false);
  });
}

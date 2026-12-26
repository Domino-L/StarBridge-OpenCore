import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/member_filters.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_management_directory.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';
import 'member_version_test.dart' show openFleet, choose;

void main() {
  for (final fail in [false, true]) {
    testWidgets('selection before observation, binding fails: $fail', (
      t,
    ) async {
      final p = ManagementFake()..held = Completer();
      p.pages['getMembers']!['members'] = [
        member()..['officialFleetRoleEditable'] = true,
      ];
      final binding = p.pages['readMemberRoles']!..['grants'] = [];
      await openFleet(t, p);
      expect(p.inFlight, 1);
      await choose(t, ['成员甲', '批量操作']);
      final observation = p.held!;
      p.held = null;
      if (fail) p.readError = const FormatException();
      await choose(t, ['批量设置角色']);
      p.readError = null;
      expect(p.reads.where((r) => r.$1 == 'readMemberRoles'), hasLength(2));
      observation.complete(binding);
      await choose(t, ['召集员', '确认']);
      if (fail) {
        expect(p.writes, isEmpty);
        expect(find.text('已跳过 1'), findsOneWidget);
        expect(find.textContaining('无法核实成员身份或权限'), findsOneWidget);
      } else {
        expect(p.writes.single.$1, 'assignRole');
        expect(
          p.writes.single.$2['expectedTargetMembershipEpoch'],
          binding['membershipEpoch'],
        );
        expect(find.text('成功 1'), findsOneWidget);
      }
    });
  }
  test(
    'filtered pages retain selection until a complete unfiltered reload',
    () async {
      final p = ManagementFake();
      addTearDown(p.changes.close);
      final d = FleetManagementDirectory(p, p, source, () async {})
        ..describe = (m) => MemberFacts(m.memberRef, m.callsign);
      addTearDown(d.dispose);
      await d.load();
      d.toggle(target);
      p.pages['getMembers']!['members'] = [member(self: true)];
      await d.load(query: '本人');
      expect(d.picked, contains(target));
      await d.load(query: '');
      expect(d.picked, isEmpty);
      expect(d.selected, isEmpty);
    },
  );
  for (final kind in ['epoch', 'missing', 'rank', 'denied']) {
    testWidgets('stale selection skipped: $kind', (t) async {
      final p = ManagementFake();
      final m = member()..['officialFleetRoleEditable'] = true;
      p.pages['getMembers']!['members'] = [m];
      await openFleet(t, p);
      await choose(t, ['成员甲', '批量操作', '批量设置角色', '召集员']);
      if (kind == 'epoch') {
        p.pages['readMemberRoles']!['membershipEpoch'] = 'new';
      }
      if (kind == 'missing') p.pages['getMembers']!['members'] = [];
      if (kind == 'rank') m['officialRankValue'] = 5;
      if (kind == 'denied') m['officialFleetRoleEditable'] = false;
      await choose(t, ['确认']);
      expect(p.writes, isEmpty);
      expect(find.text('已跳过 1'), findsOneWidget);
    });
  }
}

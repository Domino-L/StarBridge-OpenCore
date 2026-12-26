import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';

import '../official_fleet/official_fleet_governance_test_support.dart';

Future<void> openFleet(WidgetTester t, ManagementFake port) async {
  addTearDown(port.changes.close);
  await pump(
    t,
    SizedBox(
      width: 760,
      height: 680,
      child: OfficialFleetRoleSettings(
        port: port,
        source: source,
        summary: port,
        showMembers: true,
        onAuthorityRead: () async {},
      ),
    ),
  );
}

Future<void> choose(WidgetTester t, List<String> labels) async {
  for (final label in labels) {
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }
}

void main() {
  // Each grant: field overrides on a copy of the fake's grant. `drop` removes
  // the field; 'cur' / 'prev' stand for the member's current / an old epoch.
  const drop = Object();
  const past = '2000-01-01T00:00:00Z';
  const future = '2099-01-01T00:00:00Z';
  final cases = <String, (List<Map<String, Object?>>, bool, String)>{
    'current': (
      [
        {'e': 'cur', 'x': future},
      ],
      false,
      '成功 1',
    ),
    'no expiry': (
      [
        {'e': 'cur', 'x': null},
      ],
      false,
      '成功 1',
    ),
    'missing fields': ([{}], false, '回执未定 1'),
    'expired': (
      [
        {'e': 'cur', 'x': past},
      ],
      true,
      '成功 1',
    ),
    'previous epoch alone': (
      [
        {'e': 'prev'},
      ],
      true,
      '成功 1',
    ),
    'false + undecided': (
      [
        {'e': 'cur', 'x': past},
        {},
      ],
      false,
      '回执未定 1',
    ),
    'false + current': (
      [
        {'e': 'cur', 'x': past},
        {'e': 'cur', 'x': future},
      ],
      false,
      '成功 1',
    ),
    'all out of force': (
      [
        {'e': 'prev'},
        {'e': 'cur', 'x': past},
      ],
      true,
      '成功 1',
    ),
    'no permission version': (
      [
        {'e': 'cur', 'x': future, 'v': drop},
      ],
      false,
      '回执未定 1',
    ),
    'null epoch': (
      [
        {'e': null, 'x': future},
      ],
      false,
      '回执未定 1',
    ),
    'unreadable expiry': (
      [
        {'e': 'cur', 'x': '不是时间'},
      ],
      false,
      '回执未定 1',
    ),
    'expiry without zone': (
      [
        {'e': 'cur', 'x': '2099-01-01T00:00:00'},
      ],
      false,
      '回执未定 1',
    ),
    'unavailable': (
      [
        {'e': 'cur', 'x': past},
      ],
      true,
      '回执未定 1',
    ),
  };
  for (final MapEntry(key: name, value: (rows, sends, text)) in cases.entries) {
    testWidgets('existing fleet grant: $name', (t) async {
      final p = ManagementFake();
      final page = p.pages['readMemberRoles']!;
      final base = (page['grants'] as List).single as Map<String, Object?>;
      var n = 0;
      page['grants'] = [
        for (final row in rows)
          {
            for (final f in base.entries)
              if (f.key != 'membershipEpoch' && f.key != 'expiresAt')
                f.key: f.value,
            'grantId': '${base['grantId']}-${n++}',
            if (row.containsKey('e'))
              'membershipEpoch': switch (row['e']) {
                'cur' => page['membershipEpoch'],
                'prev' => 'previous-epoch',
                final other => other,
              },
            if (row.containsKey('x')) 'expiresAt': row['x'],
          }..removeWhere(
            (k, v) => k == 'permissionVersion' && identical(row['v'], drop),
          ),
      ];
      if (name == 'unavailable') p.outcomes.add('unavailable');
      (p.pages['getMembers']!['members'] as List)
              .first['officialFleetRoleEditable'] =
          true;
      await openFleet(t, p);
      await choose(t, ['成员甲', '批量操作', '批量设置角色', '召集员', '确认']);
      if (sends) {
        expect(p.writes.single.$1, 'assignRole');
        expect(
          p.writes.single.$2['expectedTargetMembershipEpoch'],
          page['membershipEpoch'],
        );
      } else {
        expect(p.writes, isEmpty);
      }
      expect(find.text(text), findsWidgets);
    });
  }

  testWidgets(
    'a conflict freezes subsequent targets until fresh confirmation',
    (t) async {
      final p = ManagementFake();
      p.pages['getMembers']!['members'] = [
        for (int i = 0; i < 7; i++)
          {
            'officialFleetRoleEditable': true,
            'memberRef': 'm$i',
            'callsign': '成员$i',
          },
      ];
      p.onWrite = (_, fields) async {
        final next = templates();
        (next['roles'] as List).first['permissionVersion'] = 2;
        p.pages['readRoleTemplates'] = next;
        return 'conflict';
      };
      await openFleet(t, p);
      await choose(t, [
        for (int i = 0; i < 7; i++) '成员$i',
        '批量操作',
        '批量设置角色',
        '召集员',
        '确认',
      ]);
      expect(p.writes.length, 3);
      expect(
        p.writes.every((w) => w.$2['expectedRolePermissionVersion'] == 1),
        isTrue,
      );
      expect(find.text('待重新确认 7'), findsWidgets);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/communities/community_activity_permissions_editor.dart';
import 'package:starbridge_flutter/features/communities/community_roles_port.dart';
import 'package:starbridge_flutter/features/communities/community_activity_manager.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'community_workspace_test.dart' show workspacePayload;

import '../../_support/organization_activity_wire.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

CommunityRole role(
  String key,
  String name, {
  bool enabled = true,
  bool fixed = false,
}) => CommunityRole(
  key: key,
  name: name,
  description: '',
  color: '#123456',
  sortOrder: 0,
  system: fixed,
  enabled: enabled,
  memberCount: 0,
  permissions: [],
);

Map<String, Object?> receipt(String revision, String fingerprint) => {
  'code': 'EXAMPLE',
  'revision': revision,
  'fingerprint': fingerprint,
  'roleKeys': <String>[],
  'editableRoleKeys': ['custom_enabled'],
  'editableMemberIds': ['member-synthetic'],
  'memberOverrides': [
    {'memberId': 'member-synthetic', 'allowed': false},
  ],
};

final _roles = [
  role('fleet_commander', 'Owner', fixed: true),
  role('fleet_deputy_commander', 'Administrator', fixed: true),
  role('custom_enabled', 'Enabled role'),
  role('custom_disabled', 'Disabled role', enabled: false),
];

Widget editor(
  ActivityWire wire, {
  bool canManage = false,
  String? selfRole,
  Future<bool> Function()? confirmManager,
}) => scopedApp(
  SizedBox(
    width: 680,
    child: ListView(
      children: [
        CommunityActivityPermissionsEditor(
          session: wire.session,
          code: 'EXAMPLE',
          roles: _roles,
          canManage:
              canManage ||
              (selfRole != null &&
                  knownCommunityActivityManager(
                    CommunityWorkspace.parse({
                      ...workspacePayload(),
                      'members': [
                        {
                          ...(workspacePayload()['members'] as List).single
                              as Map<String, Object?>,
                          'roleTitle': selfRole,
                        },
                      ],
                    }),
                    _roles,
                  )),
          confirmManager: confirmManager,
        ),
      ],
    ),
  ),
  InteractionSuite.standard,
);

void main() {
  testWidgets('unsupported community permissions show coming soon', (
    tester,
  ) async {
    final wire = ActivityWire();
    wire.other = (request) =>
        wire.reply(request, {}, error: 'ACTIVITIES_SCOPE_UNSUPPORTED');
    await tester.pumpWidget(editor(wire, canManage: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('community-activity-permissions')));
    await tester.pumpAndSettle();
    expect(find.text('即将开放'), findsOneWidget);
    expect(find.text('会在服务器更新后开放'), findsOneWidget);
    expect(find.text('活动暂时不可用'), findsNothing);
    expect(
      find.byKey(const Key('community-activity-permissions-refresh')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => wire.session.close());
  });

  // Review P2-2: an unsupported scope never reads member pages to confirm a
  // manager; without local knowledge the editor simply stays hidden.
  testWidgets('unsupported community permissions skip manager confirmation', (
    tester,
  ) async {
    final wire = ActivityWire();
    var confirmations = 0;
    wire.other = (request) =>
        wire.reply(request, {}, error: 'ACTIVITIES_SCOPE_UNSUPPORTED');
    await tester.pumpWidget(
      editor(
        wire,
        confirmManager: () async {
          confirmations++;
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(confirmations, 0);
    expect(
      find.byKey(const Key('community-activity-permissions')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets(
    'individual rows page by receipt and unconfirmed members are disabled',
    (tester) async {
      size(tester, const Size(900, 880));
      final wire = ActivityWire();
      final offsets = <Object?>[];
      wire.other = (request) {
        final offset = request.payload['memberOffset'];
        offsets.add(offset);
        wire.reply(request, {
          ...receipt('revision', 'fingerprint'),
          'editableMembers': [
            if (offset == 0) {'memberId': 'unmatched', 'displayName': '不可编辑'},
            if (offset == 100)
              {'memberId': 'member-synthetic', 'displayName': '北辰'},
          ],
          if (offset == 0) 'nextMemberOffset': 100,
        });
      };
      await tester.pumpWidget(editor(wire, canManage: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('community-activity-permissions')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('community-activity-new-individual')),
      );
      await tester.pumpAndSettle();
      expect(find.text('无法确认对应成员'), findsOneWidget);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>),
            )
            .onSelectionChanged,
        isNull,
      );
      await tester.ensureVisible(find.text('下一页'));
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(offsets, [0, 100]);
      expect(find.text('北辰'), findsOneWidget);
      expect(find.text('无法确认对应成员'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => wire.session.close());
    },
  );

  testWidgets(
    'fixed administrator sees first-read failure from workspace identity',
    (tester) async {
      final wire = ActivityWire();
      wire.other = (request) => wire.reply(request, {}, error: 'AMBIGUOUS');
      await tester.pumpWidget(editor(wire, selfRole: 'Administrator'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('community-activity-permissions')));
      await tester.pumpAndSettle();
      expect(find.text('这个组织的成员信息暂时对不上，请稍后再试'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => wire.session.close());
    },
  );

  testWidgets('permission editor names pending read and save separately', (
    tester,
  ) async {
    size(tester, const Size(900, 880));
    final wire = ActivityWire();
    BridgeEnvelope? pending;
    wire.other = (request) => pending = request;
    await tester.pumpWidget(editor(wire, canManage: true));
    await tester.pump();
    await tester.tap(find.byKey(const Key('community-activity-permissions')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('正在读取权限'), findsOneWidget);
    wire.reply(pending!, receipt('rev 0', 'opaque:0'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('community-activity-role:custom_enabled')),
    );
    // The save button turns on in the frame after the edit.
    await tester.pump();
    final save = find.byKey(const Key('community-activity-permissions-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(find.text('正在保存', skipOffstage: false), findsOneWidget);
    wire.reply(pending!, receipt('rev 1', 'opaque:1'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets('denied non-owner does not see an editor', (tester) async {
    size(tester, const Size(900, 880));
    final wire = ActivityWire();
    wire.other = (request) =>
        wire.reply(request, {}, error: 'communities.notAllowed');
    await tester.pumpWidget(editor(wire));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('community-activity-permissions')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets(
    'authorized editor handles role edits preserve individual settings through consecutive saves',
    (tester) async {
      size(tester, const Size(900, 880));
      final wire = ActivityWire();
      final saves = <Map<String, Object?>>[];
      wire.other = (request) {
        if (request.name == communityActivityPermissionsSave) {
          saves.add(
            (request.payload['activityPermissions'] as Map)
                .cast<String, Object?>(),
          );
        }
        wire.reply(
          request,
          receipt('rev ${saves.length}', 'opaque:${saves.length}'),
        );
      };
      await tester.pumpWidget(editor(wire));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('community-activity-permissions')));
      await tester.pumpAndSettle();
      expect(find.text('固定有'), findsNWidgets(2));
      expect(find.text('启用后才能勾选'), findsOneWidget);
      expect(find.text('新设个人项'), findsOneWidget);
      expect(find.byType(DropdownButton<String>), findsNothing);
      final disabled = tester.widget<CheckboxListTile>(
        find.byKey(const Key('community-activity-role:custom_disabled')),
      );
      expect(disabled.onChanged, isNull);
      final enabled = find.byKey(
        const Key('community-activity-role:custom_enabled'),
      );
      final save = find.byKey(const Key('community-activity-permissions-save'));
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(enabled);
        await tester.tap(enabled);
        await tester.pump();
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
      }
      expect(saves, hasLength(2));
      for (final (i, fields) in saves.indexed) {
        expect(fields['expectedRevision'], 'rev $i');
        expect(fields['expectedFingerprint'], 'opaque:$i');
        expect(fields['roleKeys'], ['custom_enabled']);
        expect(fields['memberOverrides'], [
          {'memberId': 'member-synthetic', 'allowed': false},
        ]);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => wire.session.close());
    },
  );

  for (final (code, message) in const [
    ('ACTIVITY_PERMISSIONS_CONFLICT', '别人刚改过，请刷新后再改'),
    ('AMBIGUOUS', '这个组织的成员信息暂时对不上，请稍后再试'),
    ('ACTIVITY_ROLE_NOT_EDITABLE', '停用的角色不能勾选'),
    ('ACTIVITY_WRITE_RESULT_UNKNOWN', '不确定有没有保存成功，请刷新确认'),
    ('communities.notAllowed', '当前无法访问此组织，请返回组织列表刷新。'),
    ('activities.upgradeRequired', '活动需要更新后才能用'),
  ]) {
    testWidgets('permission failure $code uses the corresponding message', (
      tester,
    ) async {
      final wire = ActivityWire();
      wire.other = (request) => wire.reply(request, {}, error: code);
      await tester.pumpWidget(editor(wire, canManage: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('community-activity-permissions')));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => wire.session.close());
    });
  }
}

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../_support/official_fleet_motion_helpers.dart' show clientTheme;

import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_editor.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';

import 'official_fleet_governance_test_support.dart'
    show ManagementFake, memberPage, pump, pumpDialog, source, templates;

const _list = Key('fleet-role-list');
const _detail = Key('fleet-role-detail');
Finder _roleRow(String name) => find.descendant(
  of: find.byKey(_list),
  matching: find.widgetWithText(ListTile, name),
);
const _name = Key('role-name');
const _save = Key('role-save');
const _permission = ValueKey('role-audit.view');

StarBridgeActionButton _action(WidgetTester tester, String key) =>
    tester.widget<StarBridgeActionButton>(
      find
          .ancestor(
            of: find.byKey(Key(key)),
            matching: find.byType(StarBridgeActionButton),
          )
          .first,
    );

GovernanceRow _role() => governanceRows(templates()['roles']).first;

ManagementFake _observedPort({bool stale = false}) {
  final page = memberPage();
  final role = _role();
  return ManagementFake()
    ..pages['readRoleTemplates'] = {
      ...templates(),
      'revision': page['policyRevision'],
    }
    ..pages['readMemberRoles'] = {
      ...page,
      'grants': [
        for (final grant in governanceRows(page['grants']))
          {
            ...grant,
            'permissionVersion': stale ? -1 : role['permissionVersion'],
          },
      ],
    };
}

Future<void> _settings(
  WidgetTester tester,
  ManagementFake port, {
  double width = 1000,
  bool members = false,
}) async {
  addTearDown(port.changes.close);
  Widget view(bool show) => SizedBox(
    height: 900,
    child: OfficialFleetRoleSettings(
      port: port,
      source: source,
      summary: port,
      showMembers: show,
      onAuthorityRead: () async {},
    ),
  );
  await pump(tester, view(true), window: Size(width, 1000));
  if (!members) await pump(tester, view(false), window: Size(width, 1000));
}

Future<void> _activeEditor(
  WidgetTester tester,
  ManagementFake port, {
  GovernanceRow? role,
  InteractionSuite? suite,
}) async {
  addTearDown(port.changes.close);
  final editor = OfficialFleetRoleEditor(
    port: port,
    source: source,
    page: port.pages['readRoleTemplates'] ?? templates(),
    role: role,
    onChanged: () async {},
  );
  await pumpDialog(
    tester,
    suite == null ? editor : Theme(data: clientTheme(suite), child: editor),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets(
      'review P1 first outside Save tap only dismisses colour menu ${suite.name}',
      (tester) async {
        final port = ManagementFake();
        await _activeEditor(tester, port, suite: suite);
        await tester.enterText(find.byKey(_name), '新角色');
        await _tap(
          tester,
          find.ancestor(
            of: find.byKey(_permission),
            matching: find.byType(StarBridgeCheckboxTile),
          ),
        );
        final choice = find.byKey(const Key('role-color-choice'));
        final dropdown = tester.widget<DropdownButton<String>>(
          find.descendant(
            of: choice,
            matching: find.byType(DropdownButton<String>),
          ),
        );
        final otherColor = dropdown.items!
            .firstWhere((item) => item.value != dropdown.value)
            .value!;
        await tester.ensureVisible(find.byKey(_save));
        await _tap(tester, choice);
        expect(find.text(otherColor), findsOneWidget);
        final save = find.byKey(_save);
        final saveRect = tester.getRect(save);
        // The menu overlaps the top of Save at this dialog size. Use its visible
        // lower edge and prove the pointer is outside the actual menu surface.
        final savePoint = Offset(saveRect.center.dx, saveRect.bottom - 4);
        final menu = find
            .ancestor(
              of: find.text(otherColor),
              matching: find.byType(Material),
            )
            .first;
        expect(tester.getRect(menu).contains(savePoint), isFalse);
        expect(_action(tester, 'role-save').onActivate, isNotNull);
        expect(
          (Offset.zero & tester.view.physicalSize).contains(savePoint),
          isTrue,
        );
        final click = await tester.startGesture(
          savePoint,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 150));
        await click.up();
        await tester.pumpAndSettle();
        expect(find.text(otherColor), findsNothing);
        expect(
          port.writes,
          isEmpty,
          reason: 'Dismissal must not call manageRoleTemplates',
        );
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(port.writes, hasLength(1));
        expect(port.writes.single.$1, 'manageRoleTemplates');
      },
    );
  }

  testWidgets('dialog delete entry stays outlined and disabled while locked', (
    tester,
  ) async {
    final port = ManagementFake();
    final pending = Completer<String>();
    port.onWrite = (_, _) => pending.future;
    addTearDown(() {
      if (!pending.isCompleted) pending.complete('accepted');
    });
    await _activeEditor(tester, port, role: _role());
    expect(_action(tester, 'role-delete').kind, StarBridgeActionKind.secondary);
    await tester.enterText(find.byKey(_name), '改名');
    await tester.tap(find.byKey(_save));
    await tester.pump();
    final action = _action(tester, 'role-delete');
    expect(action.kind, StarBridgeActionKind.secondary);
    expect(action.onActivate, isNull);
    final entry = find.byKey(const Key('role-delete'));
    expect(tester.widget(entry), isA<OutlinedButton>());
    expect(tester.widget<OutlinedButton>(entry).onPressed, isNull);
    pending.complete('accepted');
    await tester.pumpAndSettle();
  });

  testWidgets(
    'wide role rows show name, real color and observed member count',
    (tester) async {
      final port = _observedPort();
      await _settings(tester, port);
      expect(
        tester.getTopLeft(find.byKey(_detail)).dx,
        greaterThan(tester.getTopLeft(find.byKey(_list)).dx),
      );
      final row = _roleRow('召集员');
      expect(
        find.descendant(of: row, matching: find.text('召集员')),
        findsOneWidget,
      );
      final swatch = tester.widget<FleetRoleSwatch>(
        find.descendant(of: row, matching: find.byType(FleetRoleSwatch)),
      );
      expect(swatch.value, fleetRoleColorValue(_role()));

      expect(
        find.descendant(of: row, matching: find.text('1 位成员')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a member listed twice is counted once (review P4 R1 P1)', (
    tester,
  ) async {
    final port = _observedPort();
    // The directory moved between page reads: the same memberRef comes back
    // twice. It must not count as two members.
    final directory = port.pages['getMembers']!;
    final rows = governanceRows(directory['members']).toList();
    port.pages['getMembers'] = {
      ...directory,
      'members': [...rows, ...rows],
    };
    await _settings(tester, port);

    final row = _roleRow('召集员');
    expect(
      find.descendant(of: row, matching: find.textContaining('2 位')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting another role updates the detail', (tester) async {
    final port = ManagementFake();
    final role = _role();
    port.pages['readRoleTemplates'] = {
      ...templates(),
      'roles': [
        role,
        {
          ...role,
          'roleKey': 'other-role',
          'metadata': {'displayName': '第二角色'},
        },
      ],
    };
    await _settings(tester, port);
    await _tap(tester, _roleRow('第二角色'));
    expect(
      find.descendant(of: find.byKey(_detail), matching: find.text('第二角色')),
      findsOneWidget,
    );
    expect(find.byKey(_save), findsNothing);
  });

  testWidgets('narrow role details stack below the list', (tester) async {
    await _settings(tester, ManagementFake(), width: 670);
    final list = tester.getRect(find.byKey(_list));
    final detail = tester.getRect(find.byKey(_detail));
    expect(detail.left, list.left);
    expect(detail.top, greaterThan(list.bottom));
  });

  testWidgets('create and edit both require at least one permission', (
    tester,
  ) async {
    final port = ManagementFake();
    await _activeEditor(tester, port);
    await tester.enterText(find.byKey(_name), '新角色');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<StarBridgeActionButton>(
            find
                .ancestor(
                  of: find.byKey(_save),
                  matching: find.byType(StarBridgeActionButton),
                )
                .first,
          )
          .onActivate,
      isNull,
    );
    expect(find.text('请至少选择一项权限。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());

    final role = {
      ..._role(),
      'permissions': [
        {'capability': 'audit.view', 'canUse': true, 'canDelegate': false},
      ],
    };
    final editor = ManagementFake()
      ..pages['readRoleTemplates'] = {
        ...templates(),
        'roles': [role],
      };
    await _activeEditor(tester, editor, role: role);
    await _tap(tester, find.byKey(_permission));
    expect(
      tester
          .widget<StarBridgeActionButton>(
            find
                .ancestor(
                  of: find.byKey(_save),
                  matching: find.byType(StarBridgeActionButton),
                )
                .first,
          )
          .onActivate,
      isNull,
    );
    expect(find.text('请至少选择一项权限。'), findsOneWidget);
    expect(editor.writes, isEmpty);
  });

  testWidgets('outdated grant is shown and can be revoked as outdated', (
    tester,
  ) async {
    final port = _observedPort(stale: true);
    await _settings(tester, port, members: true);
    expect(find.textContaining('需要重新确认'), findsOneWidget);
    await _tap(tester, find.text('⋯').first);
    await _tap(tester, find.text('撤销角色'));
    expect(find.text('需要重新确认'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('assign-option-rally-lead')));
    await _tap(tester, find.byKey(const Key('member-role-assign')));
    expect(port.writes.single.$1, 'revokeRole');
  });

  testWidgets('permission edit keeps an existing delegation bit', (
    tester,
  ) async {
    final role = {
      ..._role(),
      'permissions': [
        {'capability': 'audit.view', 'canUse': true, 'canDelegate': true},
      ],
    };
    final port = ManagementFake()
      ..pages['readRoleTemplates'] = {
        ...templates(),
        'roles': [role],
      };
    await _activeEditor(tester, port, role: role);
    await _tap(tester, find.byKey(const ValueKey('role-announcements.manage')));
    await _tap(tester, find.byKey(_save));
    expect(port.writes.first.$1, 'updateRolePermissions');
    expect(
      port.writes.first.$2['permissions'],
      contains(
        equals({
          'capability': 'audit.view',
          'canUse': true,
          'canDelegate': true,
        }),
      ),
    );
  });

  testWidgets('existing roles open with saved permissions and optional color', (
    tester,
  ) async {
    final current = _role();
    final legacy = {
      ...current,
      'roleKey': 'legacy-role',
      'metadata': {'displayName': '旧角色'},
    };
    for (final role in [current, legacy]) {
      final port = ManagementFake()
        ..pages['readRoleTemplates'] = {
          ...templates(),
          'roles': [current, legacy],
        };
      await _activeEditor(tester, port, role: role);
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<TextField>(find.byKey(_name)).controller!.text,
        (role['metadata'] as Map)['displayName'],
      );
      expect(
        tester
            .widget<StarBridgeCheckboxTile>(
              find
                  .ancestor(
                    of: find.byKey(_permission),
                    matching: find.byType(StarBridgeCheckboxTile),
                  )
                  .first,
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<StarBridgeActionButton>(
              find
                  .ancestor(
                    of: find.byKey(_save),
                    matching: find.byType(StarBridgeActionButton),
                  )
                  .first,
            )
            .onActivate,
        isNotNull,
      );
      expect(port.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('create submits the selected palette color', (tester) async {
    final port = ManagementFake();
    await _activeEditor(tester, port);
    await tester.enterText(find.byKey(_name), '新角色');
    await _tap(tester, find.byKey(_permission));
    final choice = find.byKey(const Key('role-color-choice'));
    expect(find.text('用颜色区分角色。'), findsOneWidget);
    final dropdown = tester.widget<DropdownButton<String>>(
      find.descendant(
        of: choice,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    final color = dropdown.items!
        .firstWhere((item) => item.value != dropdown.value)
        .value!;
    await _tap(tester, choice);
    await _tap(tester, find.text(color).last);
    await _tap(tester, find.byKey(_save));
    expect((port.writes.single.$2['metadata'] as Map)['color'], color);
  });

  testWidgets('delete previews the affected members and role permissions', (
    tester,
  ) async {
    final port = _observedPort();
    await _settings(tester, port);

    await _tap(tester, find.text('编辑'));
    expect(_action(tester, 'role-delete').kind, StarBridgeActionKind.quiet);
    await _tap(tester, find.byKey(const Key('role-delete')));
    expect(
      _action(tester, 'role-delete-confirm').kind,
      StarBridgeActionKind.danger,
    );
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('1 位成员')),
      findsOneWidget,
    );
    final directory = port.pages['getMembers']!;
    final target = governanceRows(directory['members'])
        .firstWhere((row) => row['memberRef'] == memberPage()['targetRef']);
    expect(
      find.descendant(
        of: dialog,
        matching: find.textContaining(target['callsign'] as String),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('操作记录')),
      findsOneWidget,
    );
    expect(port.writes, isEmpty);
  });

  testWidgets('switching roles asks before dropping inline edits', (
    tester,
  ) async {
    final role = _role();
    final port = ManagementFake()
      ..pages['readRoleTemplates'] = {
        ...templates(),
        'roles': [
          role,
          {
            ...role,
            'roleKey': 'other-role',
            'metadata': {'displayName': '第二角色'},
          },
        ],
      };
    await _settings(tester, port);
    await _tap(tester, find.text('编辑'));
    await tester.enterText(find.byKey(_name), '未保存');
    await tester.pumpAndSettle();
    await _tap(tester, _roleRow('第二角色'));
    expect(find.text('有未保存的角色修改'), findsWidgets);
    expect(
      tester
          .widget<StarBridgeActionButton>(
            find.widgetWithText(StarBridgeActionButton, '放弃修改'),
          )
          .kind,
      StarBridgeActionKind.primary,
    );
    await _tap(tester, find.text('继续编辑'));
    expect(find.byKey(_save), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(_name)).controller!.text, '未保存');
    await _tap(tester, _roleRow('第二角色'));
    await _tap(tester, find.widgetWithText(StarBridgeActionButton, '放弃修改'));
    expect(find.byKey(_save), findsNothing);
    expect(
      find.descendant(of: find.byKey(_detail), matching: find.text('第二角色')),
      findsOneWidget,
    );
    expect(port.writes, isEmpty);
  });
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_navigation.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_member_management_shell.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_management.dart';
import 'package:starbridge_flutter/features/communities/community_roles_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_settings_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rank_settings.dart';

import '../official_fleet/official_fleet_governance_test_support.dart'
    show source, ManagementFake, sample;

import 'package:starbridge_flutter/features/communities/community_member_management.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import '../communities/community_workspace_test.dart' show workspacePayload;
import '../communities/community_settings_workspace_test.dart';
import '../friends/social_layout_test.dart' show loadFonts;
import '../official_fleet/official_fleet_governance_test_support.dart'
    show pump;

Finder tab(String id) => find.byKey(ValueKey('member-mgmt-tab-$id'));
StarBridgeChoiceNavigation nav(WidgetTester t) =>
    t.widget(find.byKey(const Key('member-mgmt-tabs')));
Widget fleet({bool manage = true, bool ranks = true, bool audit = true}) {
  final pane = fleetMemberManagement(
    identity: 'test',
    roles: manage ? (members) => Text(members ? 'one' : 'two') : null,
    ranks: ranks ? () => const Text('three') : null,
    activity: manage ? () => const Text('four') : null,
    audit: audit ? () => const Text('five') : null,
  ).single;
  expect(pane.id, memberManagement);
  return SizedBox(height: 650, child: pane.builder((_) async {}));
}

void main() {
  setUpAll(loadFonts);
  testWidgets('fleet tabs, next permitted tab and independent audit', (
    t,
  ) async {
    await pump(t, fleet(), window: const Size(1280, 800));
    expect(nav(t).choices.map((e) => e.id), [
      'members',
      'roles',
      'ranks',
      'activity',
      'audit',
    ]);
    expect(nav(t).selected, 'members');
    await t.tap(tab('ranks'));
    await t.pumpAndSettle();
    await pump(t, fleet(ranks: false));
    expect(nav(t).selected, 'activity');
    await pump(t, fleet(manage: false, ranks: false));
    expect(nav(t).choices.single.id, 'audit');
    expect(find.text('five'), findsOneWidget);
  });
  testWidgets('community loses role access and keeps its audit page', (
    t,
  ) async {
    final port = SettingsTestPort();
    addTearDown(port.close);
    Widget workspace(bool edit) {
      final row = workspacePayload(target: target);
      final access = row['access'] as Map;
      access.addAll(<String,bool>{
        'isOwner': false,
        'canRemoveMembers': false,
        'canViewLogs': true,
        'canEditProfile': edit,
      });
      return SizedBox(
        height: 760,
        child: CommunitySettingsWorkspace(
          port: port,
          workspace: CommunityWorkspace.parse(row),
          targetRef: target,
          onMembers: () {},
          dangerActions: const SizedBox(),
          hasDangerActions: false,
        ),
      );
    }

    await pump(t, workspace(true));
    await select(t, 'roles');
    expect(nav(t).selected, 'roles');
    await pump(t, workspace(false));
    expect(nav(t).choices.single.id, 'audit');
    expect(nav(t).selected, 'audit');
    await t.pumpWidget(const SizedBox());
    await pump(t, workspace(false));
    await select(t, 'memberManagement');
    expect(nav(t).selected, 'audit');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('dirty rank requires confirmation and discard resets draft', (
    t,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    final page = {
      ...sample('cxgov-ranks'),
      'write': {'state': 'allowed', 'reason': 'explicitRootControl'},
    };
    final pane = fleetMemberManagement(
      identity: 'rank',
      roles: null,
      activity: null,
      ranks: () => OfficialFleetRankSettings(
        port: port,
        source: source,
        initial: page,
        onAuthorityRead: () async {},
      ),
      audit: () => const Text('log'),
    ).single;
    await pump(t, SizedBox(height: 740, child: pane.builder((_) async {})));
    final box = find.byKey(const Key('rank-2-announcements'));
    final before = t.widget<Checkbox>(box).value;
    await t.tap(box);
    await t.pump();
    await t.tap(tab('audit'));
    await t.pumpAndSettle();
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(nav(t).selected, 'ranks');
    expect(t.widget<Checkbox>(box).value, isNot(before));
    await t.tap(tab('audit'));
    await t.pumpAndSettle();
    await t.tap(find.text('放弃修改').last);
    await t.pumpAndSettle();
    expect(nav(t).selected, 'audit');
    await t.tap(tab('ranks'));
    await t.pumpAndSettle();
    expect(t.widget<Checkbox>(box).value, before);
    await t.pumpWidget(const SizedBox());
  });
  test('community grants do not imply each other', () {
    final port = SettingsTestPort();
    addTearDown(port.close);
    CommunityManagementAccess grants(String? key) {
      final row = workspacePayload(target: target);
      final access = row['access'] as Map;
      for (final field in [
        'isOwner',
        'canRemoveMembers',
        'canViewLogs',
        'canEditProfile',
      ]) {
        access[field] = field == key;
      }
      return CommunityManagementAccess(port, CommunityWorkspace.parse(row));
    }

    final logs = grants('canViewLogs');
    expect(logs.audit, isTrue);
    expect(logs.members || logs.roles, isFalse);
    final removal = grants('canRemoveMembers');
    expect(removal.members, isTrue);
    expect(removal.roles || removal.audit, isFalse);
    expect(grants(null).visible, isFalse);
  });
  testWidgets('community shortcuts, retained state and cancelled tab leave', (
    t,
  ) async {
    await openSettings(t, size: const Size(1280, 800));
    await t.tap(find.byKey(const Key('settings-quick-members')));
    await t.pumpAndSettle();
    expect(nav(t).selected, 'members');
    await select(t, 'overview');
    await t.tap(find.byKey(const Key('settings-quick-roles')));
    await t.pumpAndSettle();
    expect(nav(t).selected, 'roles');
    final roles = t.state(find.byType(CommunityRolesDialog));
    await t.tap(tab('audit'));
    await t.pumpAndSettle();
    await t.tap(tab('roles'));
    await t.pumpAndSettle();
    expect(t.state(find.byType(CommunityRolesDialog)), same(roles));
    await t.tap(find.byKey(const Key('role-custom_navigation')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('role-name')), '新名称');
    await t.tap(tab('members'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('roles-confirm-cancel')));
    await t.pumpAndSettle();
    expect(nav(t).selected, 'roles');
    expect(find.text('新名称'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Windows 1280x800 theme and tab changes keep origins', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      (Offset, Offset)? origin, fleetOrigin;
      for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
        await openSettings(t, size: const Size(1280, 800), mode: mode);
        await select(t, 'memberManagement');
        expect(nav(t).choices.map((e) => e.id), ['members', 'roles', 'audit']);
        for (final id in ['members', 'roles', 'audit', 'members']) {
          await t.tap(tab(id));
          await t.pumpAndSettle();
          expect(nav(t).selected, id);
          final pair = (
            t.getTopLeft(find.byKey(const Key('member-mgmt-tabs'))),
            t.getTopLeft(find.byKey(const Key('member-mgmt-content'))),
          );
          origin ??= pair;
          expect(pair, origin);
        }
        final host = t.widget<MaterialApp>(find.byType(MaterialApp));
        await t.pumpWidget(
          MaterialApp(
            locale: host.locale,
            theme: host.theme,
            supportedLocales: host.supportedLocales,
            localizationsDelegates: host.localizationsDelegates,
            home: Scaffold(body: fleet()),
          ),
        );
        await t.pumpAndSettle();
        for (final id in ['members', 'roles', 'ranks', 'activity', 'audit']) {
          await t.tap(tab(id));
          await t.pumpAndSettle();
          expect(nav(t).selected, id);
          final pair = (
            t.getTopLeft(find.byKey(const Key('member-mgmt-tabs'))),
            t.getTopLeft(find.byKey(const Key('member-mgmt-content'))),
          );
          fleetOrigin ??= pair;
          expect(pair, fleetOrigin);
        }
        await t.pumpWidget(const SizedBox());
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

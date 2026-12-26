import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/member_filters.dart';
import 'package:starbridge_flutter/features/common/management_member_row.dart';
import 'package:starbridge_flutter/features/common/organization_holo_choice.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_removable_chip_group.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../official_fleet/official_fleet_governance_test_support.dart';
import '../communities/community_workspace_test.dart' show workspacePayload;

void main() {
  setUpAll(loadFonts);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  test('only explicitly public offline days count, including community projections', () {
    final f = MemberFilters(days: 30);
    expect(f.matches(const MemberFacts('1', 'unknown')), false);
    final row =
        (workspacePayload(target: 'a' * 32, query: '')['members'] as List).first
            as Map<String, Object?>;
    for (final state in [
      'Invisible',
      'Paused',
      'Expired',
      'Unknown',
      'Offline',
    ]) {
      final m = CommunityWorkspaceMember.parse({
        ...row,
        'online': false,
        'liveStatus': state,
        'lastOnlineDays': 30,
      });
      expect(
        f.matches(MemberFacts('1', 'member', days: m.filterOfflineDays)),
        state == 'Offline',
      );
    }
  });
  test('OR within groups, AND between groups, individual and all chips', () {
    final f = MemberFilters(days: 7, connected: true)
      ..roles.addAll({'r': '角色', 's': '角色二'})
      ..ranks.addAll(['职位', '职位二']);
    const m = MemberFacts(
      '1',
      '成员',
      rank: '职位',
      days: 30,
      connected: true,
      roles: {'s': '角色二'},
    );
    expect(f.matches(m), true);
    expect(
      f.matches(
        const MemberFacts('1', '成员', rank: '职位', days: 30, connected: true),
      ),
      false,
    );
    f.remove('r:s');
    expect(f.matches(m), false);
    for (final id in f.labels((k) => k).keys) {
      f.remove(id);
    }
    expect(f.empty, true);
  });
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets(
      'Windows 1280x800 stable batch geometry, filter dialog and chips $mode',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          final port = ManagementFake();
          addTearDown(port.changes.close);
          await pump(
            t,
            Theme(
              data: buildStarBridgeTheme(
                FutureRestraintStyle.resolve(mode),
                const Locale('zh', 'CN'),
              ),
              child: SizedBox(
                width: 700,
                height: 620,
                child: OfficialFleetRoleSettings(
                  port: port,
                  source: source,
                  showMembers: true,
                  summary: port,
                  onAuthorityRead: () async {},
                ),
              ),
            ),
            window: const Size(1280, 800),
          );
          final rows = find.byType(ManagementMemberRow);
          List<Offset> positions() => [
            t.getTopLeft(rows.first),
            t.getTopLeft(rows.at(1)),
          ];
          final initial = positions();
          final choices = find.byType(OrganizationHoloChoice);
          expect(choices, findsNWidgets(3));
          expect(t.getTopLeft(choices.first).dy, t.getTopLeft(choices.last).dy);
          expect(
            find.descendant(of: choices, matching: find.byIcon(Icons.check)),
            findsNothing,
          );
          expect(
            t.getSize(find.byKey(const Key('fleet-management-search'))).width,
            greaterThan(100),
          );
          await t.tap(rows.at(1));
          await t.pumpAndSettle();
          expect(find.text('批量操作'), findsOneWidget);
          expect(positions(), initial);
          await t.tap(find.byKey(const Key('batch-cancel')));
          await t.pumpAndSettle();
          expect(positions(), initial);
          expect(port.queries.length, 1);
          await t.tap(find.text('筛选'));
          await t.pumpAndSettle();
          expect(find.text('已读到角色的 2 人中'), findsOneWidget);
          await t.tap(find.text('7 天未上线'));
          await t.tap(find.text('领航员').last);
          await t.pumpAndSettle();
          await t.tap(find.text('应用'));
          await t.pumpAndSettle();
          await t.tap(find.text('条件 2 个'));
          await t.pumpAndSettle();
          final chips = find.byType(StarBridgeRemovableChipGroup);
          expect(t.widget<StarBridgeRemovableChipGroup>(chips).chips.length, 2);
          final group = t.widget<StarBridgeRemovableChipGroup>(chips);
          group.onRemove(group.chips.first.id, InteractionSource.keyboard);
          await t.pumpAndSettle();
          expect(t.widget<StarBridgeRemovableChipGroup>(chips).chips.length, 1);
          await t.tap(find.text('清除全部'));
          await t.pumpAndSettle();
          expect(chips, findsNothing);
          expect(port.queries.length, 2);
          expect(t.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
}

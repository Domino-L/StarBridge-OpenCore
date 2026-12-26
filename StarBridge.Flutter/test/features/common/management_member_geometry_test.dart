import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/gestures.dart';
import 'package:starbridge_flutter/features/common/management_member_row.dart';
import 'package:starbridge_flutter/features/common/management_member_table.dart';
import 'package:starbridge_flutter/features/common/organization_member_row.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../official_fleet/official_fleet_governance_test_support.dart'
    show pump;

class _Directory extends ManagementDirectory<int> {
  @override
  Future<({List<int> members, int pages})> read(int epoch) async =>
      (members: [1, 2, 5], pages: 1);
}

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
  setUpAll(loadFonts);
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    _windowsTest(
      'Windows geometry, selection, avatar and management menu $mode',
      (t) async {
        final d = _Directory();
        addTearDown(d.dispose);
        await d.load();
        await pump(
          t,
          Theme(
            data: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(mode),
              const Locale('zh', 'CN'),
            ),
            child: SizedBox(
              width: 700,
              height: 760,
              child: ManagementMemberTable<int>(
                directory: d,
                namespace: 'test',
                fleet: true,
                row: (context, n) => ManagementMember(
                  ref: '$n',
                  identity: OrganizationMemberIdentity(
                    name: n == 5 ? '长名字' * 50 : '名字$n',
                    avatar: const SizedBox.shrink(),
                  ),
                  connected: n == 1,
                  rank: '领航员',
                  days: 30,
                  roles: [
                    for (int j = 0; j < n; j++) (label: '角色$j', color: null),
                  ],
                  actions: [
                    for (final k in ['assign', 'revoke'])
                      managementAction(context, k, null, () async {}),
                  ],
                ),
              ),
            ),
          ),
          window: const Size(1280, 800),
        );
        expect(find.text('+3'), findsOneWidget);
        expect(find.byType(OrganizationMemberRoleBadge), findsNWidgets(5));
        final left = <List<double>>[];
        for (final n in [1, 2, 5]) {
          final row = find.byKey(ValueKey('$n'));
          expect(t.getSize(row).height, 52);
          left.add([
            for (final f in [
              find.byType(UserAvatarMenu),
              find.textContaining('名字'),
              find.text('领航员'),
              find.text('角色0'),
              find.text('30 天以上'),
              find.text('⋯'),
            ])
              t.getTopLeft(find.descendant(of: row, matching: f)).dx,
          ]);
        }
        expect(left[0], left[1]);
        expect(left[1], left[2]);
        expect(
          t.getTopRight(find.text('⋯').last).dx,
          lessThanOrEqualTo(t.getTopRight(find.byKey(const ValueKey('5'))).dx),
        );
        await t.tap(find.text('名字1'));
        await t.pumpAndSettle();
        expect(d.selected, {'1'});
        await t.tap(find.byKey(const ValueKey('check-1')));
        await t.pumpAndSettle();
        expect(d.selected, isEmpty);
        final avatar = find.byType(UserAvatarMenu).first;
        await t.tap(avatar);
        await t.pumpAndSettle();
        expect(d.selected, {'1'});
        await t.tap(
          avatar,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await t.pumpAndSettle();
        expect(find.byType(ProfileCardHeader), findsOneWidget);
        expect(d.selected, {'1'});
        await t.tapAt(const Offset(1100, 600));
        await t.pumpAndSettle();
        await t.tap(find.text('⋯').last);
        await t.pumpAndSettle();
        expect(find.text('设置角色'), findsOneWidget);
        expect(find.text('撤销角色'), findsOneWidget);
        final entries = t
            .widgetList<StarBridgeMenuAnchor>(find.byType(StarBridgeMenuAnchor))
            .firstWhere((a) => a.entries.any((e) => e.id == 'assign'))
            .entries;
        expect(entries.map((e) => e.id), ['assign', 'revoke']);
        expect(d.selected, {'1'});
        expect(t.takeException(), isNull);
      },
    );
  }
}

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_announcement_card.dart';
import 'package:starbridge_flutter/features/communities/community_ship_banner.dart';
import 'package:starbridge_flutter/features/common/organization_member_board.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organizations_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organizations_panel.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organization_view.dart';
import 'package:starbridge_flutter/features/communities/example_communities.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts, capture;

Map<String, Object?> fixture({String tab = 'members'}) => {
  'state': 'ready',
  'scope': 's1',
  'title': '远航者组织',
  'buttons': [
    for (final (i, title) in ['返回组织列表', '成员', '舰船', '公告', '聊天'].indexed)
      {'key': 'a${i + 1}', 'label': title, 'limit': 128},
    {
      'key': 'a6',
      'label': '搜索成员',
      'role': 'searchMembers',
      'input': '搜索成员、呼号或职务',
      'limit': 128,
    },
  ],
  'rows': [
    for (final name in ['远航者', '北辰', '回声', '白鸦']) {'title': name, 'detail': ''},
  ],
  'organization': {
    'tab': tab,
    'sections': {
      'members': 'a2',
      'ships': 'a3',
      'announcements': 'a4',
      'chat': 'a5',
    },
    'code': 'VOYAGER',
    'description': '一起探索、护航与远征。',
    'total': 24,
    'matched': 24,
    'offset': 0,
    'rows': [
      for (final (i, presence) in [
        'inGame',
        'online',
        'unknown',
        'offline',
      ].indexed)
        {
          'handle': 'Pilot_${i + 1}',
          'role': i == 0 ? '组织负责人' : '组织成员',
          'roleColor': i == 0 ? '#F5B544' : '#A5B8C3',
          'presence': presence,
          'ship': i == 0 ? 'C2 大力神' : '未进入游戏',
          'location': i == 0 ? '奥里森' : '未进入游戏',
          'server': i == 0 ? '美服' : '未进入游戏',
          'serverKind': i == 0 ? 'value' : 'placeholder',
          'shipKind': i == 0 ? 'value' : 'placeholder',
          'locationKind': i == 0 ? 'value' : 'placeholder',
          'profileKey': 'om${i + 1}',
          'isSelf': i == 0,
        },
    ],
  },
};

void main() {
  setUpAll(loadFonts);
  testWidgets('menu ships reuse client banner at wide and narrow widths', (
    tester,
  ) async {
    for (final width in [1400.0, 360.0]) {
      size(tester, Size(width, 900));
      final data = fixture(tab: 'ships');
      await tester.pumpWidget(
        app(
          MenuOrganizationsPanel(
            view: MenuFeatureView.parse(data),
            onAction: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CommunityShipBanner), findsNWidgets(4));
      expect(
        find.byKey(const ValueKey('menu-org-filter-online')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
    'menu announcements reuse client cards without mutation controls',
    (tester) async {
      size(tester, const Size(1000, 900));
      final data = fixture(tab: 'announcements');
      final org = data['organization']! as Map<String, Object?>;
      org['rows'] = [
        for (var i = 0; i < 4; i++)
          {
            'announcementState': i == 0 ? 'published' : 'archived',
            'announcementTime': '2026-09-01T12:00:00Z',
            'currentAnnouncement': i == 0,
          },
      ];
      await tester.pumpWidget(
        app(
          MenuOrganizationsPanel(
            view: MenuFeatureView.parse(data),
            onAction: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CommunityAnnouncementCard), findsNWidgets(4));
      expect(find.text('撤回'), findsNothing);
      expect(find.text('编辑'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('menu members reuse client member layout', (tester) async {
    size(tester, const Size(1400, 900));
    await tester.pumpWidget(
      app(
        MenuOrganizationsPanel(
          view: MenuFeatureView.parse(fixture()),
          onAction: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OrganizationMemberRow), findsNWidgets(4));
    expect(find.byType(OrganizationMemberHeader), findsOneWidget);
  });
  Map<String, Object?> directory({bool busy = false}) => {
    'state': 'ready',
    'scope': 's2',
    'title': '我的组织',
    'busy': busy,
    'buttons': [
      {
        'key': 'a1',
        'label': '搜索组织',
        'role': 'searchOrganizations',
        'input': '搜索已加入的组织',
        'limit': 128,
      },
    ],
    'rows': [
      for (var i = 0; i < 2; i++)
        {
          'title': i == 0 ? '远航者组织' : '深空探索协会',
          'detail': '一起探索、护航与远征。',
          'buttons': [
            {
              'key': 'a${i + 2}',
              'label': '打开组织',
              'role': 'openOrganization',
              'limit': 128,
            },
          ],
        },
    ],
    'organization': {
      'tab': 'directory',
      'total': 2,
      'matched': 2,
      'offset': 0,
      'rows': [
        for (var i = 0; i < 2; i++)
          {
            'memberCount': i == 0 ? 24 : 86,
            'relationship': i == 0 ? 'owner' : 'member',
            'language': 'zh-CN',
            'tags': '探索,贸易',
            'activeTime': '周末 19:00–23:00',
          },
      ],
    },
  };
  testWidgets(
    'client organization cards open and search with existing actions',
    (tester) async {
      size(tester, const Size(1000, 800));
      final boundary = GlobalKey(), actions = <String>[];
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: boundary,
            child: MenuOrganizationsPanel(
              view: MenuFeatureView.parse(directory()),
              onAction: (key, value) => actions.add('$key:$value'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('24 位成员'), findsOneWidget);
      expect(find.text('组织负责人'), findsOneWidget);
      await capture(tester, boundary, 'menu-organization-client-directory');
      await tester.tap(find.text('深空探索协会'));
      expect(actions, ['a3:']);
      await tester.tap(find.text('进入组织').first);
      expect(actions.last, 'a2:');
      await tester.enterText(find.byType(TextField), '远航');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(actions.last, 'a1:远航');
      await tester.pumpWidget(
        app(
          MenuOrganizationsPanel(
            view: MenuFeatureView.parse(directory(busy: true)),
            onAction: (key, value) => actions.add('$key:$value'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final count = actions.length;
      await tester.tap(find.text('深空探索协会'));
      expect(actions.length, count);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('directory compact large text remains usable', (tester) async {
    size(tester, const Size(320, 400));
    await tester.pumpWidget(
      app(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: MenuOrganizationsPanel(
            view: MenuFeatureView.parse(directory()),
            onAction: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -1500),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  test('directory display rejects remote logos and invalid member counts', () {
    for (final value in [
      'https://example.invalid/logo.png',
      'data:image/png;base64,${'a' * 28000}',
    ]) {
      final source = directory();
      ((source['organization'] as Map)['rows'] as List).first['logo'] = value;
      expect(MenuFeatureView.parse(source).state, 'unavailable');
    }
    final source = directory();
    ((source['organization'] as Map)['rows'] as List).first['memberCount'] = -1;
    expect(MenuFeatureView.parse(source).state, 'unavailable');
  });
  test('unknown and private presence share public offline without inventing online or same-server', () {
    expect(organizationPresence(true, 'AppOnline'), 'online');
    expect(organizationPresence(true, 'InGame'), 'inGame');
    expect(organizationPresence(true, 'Away'), 'away');
    for (final online in [false, true]) {
      for (final status in ['Hidden', 'Unknown', '']) {
        expect(organizationPresence(online, status), 'offline');
      }
      for (final status in [
        'Paused',
        'Invisible',
        'ManualOffline',
        'Offline',
      ]) {
        expect(organizationPresence(online, status), 'offline');
      }
    }
    expect(organizationPresence(false, 'Offline'), 'offline');
  });
  test(
    'projection rejects malformed rows and never accepts arbitrary image paths',
    () {
      final source = fixture();
      expect(MenuFeatureView.parse(source).organization!.rows.length, 4);
      final org = source['organization'] as Map;
      (org['rows'] as List).first['image'] =
          'https://invalid.example/private.jpg';
      expect(
        MenuFeatureView.parse(source).organization!.rows.first.image,
        isNull,
      );
      (org['rows'] as List).first['profileKey'] = 'account-id';
      expect(MenuFeatureView.parse(source).state, 'unavailable');
      (org['rows'] as List).removeLast();
      expect(MenuFeatureView.parse(source).state, 'unavailable');
    },
  );
  testWidgets(
    'real organization adapter tabs search paging and target leases',
    (tester) async {
      final views = <Map<String, Object?>>[];
      final session = MenuOrganizationsSession(ExampleCommunities(), views.add)
        ..show(true);
      await tester.pump();
      var view = MenuFeatureView.parse(views.last);
      expect(view.state, 'ready');
      expect(view.organization!.tab, 'chat');
      expect(view.rows, isNotEmpty);
      expect(view.organization!.navigation, isNotEmpty);
      expect(view.organization!.navigation.first.selected, isTrue);
      session.act(view.buttons.singleWhere((a) => a.role == 'members').key, '');
      await tester.pump();
      view = MenuFeatureView.parse(views.last);
      expect(view.state, 'ready');
      expect(view.organization!.tab, 'members');
      expect(view.organization!.rows[1].presence, 'online');
      expect(view.organization!.rows[3].presence, 'offline');
      final key = view.organization!.rows.first.profileKey!;
      final target = session.profileTarget(key)!;
      expect(target.source, 'community');
      expect(target.contextRef, isNotNull);
      expect(jsonEncode(views.last), isNot(contains('memberRef')));
      expect(jsonEncode(views.last), isNot(contains('targetRef')));
      session.act(
        view.buttons.singleWhere((a) => a.role == 'searchMembers').key,
        'Example_Member_1',
      );
      await tester.pump();
      view = MenuFeatureView.parse(views.last);
      expect(view.organization!.query, 'Example_Member_1');
      expect(session.profileTarget(key), isNull);
      session.act(view.buttons.singleWhere((a) => a.role == 'members').key, '');
      await tester.pump();
      view = MenuFeatureView.parse(views.last);
      expect(
        view.organization!.query,
        'Example_Member_1',
        reason: 'Re-selecting the current tab retains its search.',
      );
      for (final (tab, label) in [
        ('ships', '舰船'),
        ('announcements', '公告'),
        ('chat', '聊天'),
      ]) {
        session.act(view.buttons.singleWhere((a) => a.label == label).key, '');
        await tester.pump();
        view = MenuFeatureView.parse(views.last);
        expect(view.state, 'ready', reason: label);
        expect(view.organization!.tab, tab);
      }
      session.show(false);
      session.show(true);
      await tester.pump();
      view = MenuFeatureView.parse(views.last);
      expect(view.organization!.tab, 'chat');
      expect(view.organization!.navigation, isNotEmpty);
      session.show(false);
      expect(target.isCurrent(), isFalse);
      session.dispose();
      expect(target.isAccountCurrent(), isFalse);
    },
  );
  testWidgets('ship owner profile opens from the projected owner name', (
    tester,
  ) async {
    size(tester, const Size(1400, 1000));
    final session = MenuOrganizationsSession(ExampleCommunities(), (_) {});
    try {
      session.show(true);
      await tester.pump();
      final chat = MenuFeatureView.parse(session.currentView);
      session.act(chat.organization!.sections['ships']!, '');
      await tester.pump();

      final ships = MenuFeatureView.parse(session.currentView);
      expect(ships.state, 'ready');
      expect(ships.organization!.tab, 'ships');
      final owner = ships.organization!.rows.first;
      final profileKey = owner.profileKey;
      expect(profileKey, matches(r'^om[1-9][0-9]{0,13}$'));
      expect(session.profileTarget(profileKey!), isNotNull);

      final profiles = <String>[];
      await tester.pumpWidget(
        app(
          MenuOrganizationsPanel(
            view: ships,
            onAction: session.act,
            onProfile: profiles.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ownerName = find.descendant(
        of: find.byType(CommunityShipBanner).first,
        matching: find.text(owner.owner),
      );
      expect(ownerName, findsOneWidget);
      expect(tester.widget<Text>(ownerName).style, isNull);
      expect(profiles, isEmpty);
      await tester.tap(
        ownerName,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      );
      expect(profiles, [profileKey]);
    } finally {
      session.dispose();
    }
  });
  testWidgets('member columns avatar menu search and page status filters', (
    tester,
  ) async {
    size(tester, const Size(1400, 1000));
    final boundary = GlobalKey(), actions = <String>[], profiles = <String>[];
    await tester.pumpWidget(
      app(
        RepaintBoundary(
          key: boundary,
          child: SizedBox(
            width: 1250,
            child: MenuOrganizationsPanel(
              view: MenuFeatureView.parse(fixture()),
              onAction: (key, value) => actions.add('$key:$value'),
              onProfile: profiles.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-org-summary')), findsOneWidget);
    expect(find.text('共 24 人 · 本页在线 2 · 本页游戏中 1'), findsOneWidget);
    expect(find.text('在线与游戏人数仅统计当前页'), findsNothing);
    final first = tester
        .widgetList<OrganizationMemberRow>(find.byType(OrganizationMemberRow))
        .first;
    expect(first.entry.runtime.server.isPlaceholder, isFalse);
    expect(first.entry.runtime.ship.isPlaceholder, isFalse);
    expect(first.entry.runtime.location.isPlaceholder, isFalse);
    expect(
      tester.getCenter(find.text('美服')).dy,
      tester.getCenter(find.byType(OrganizationMemberIdentity).first).dy,
    );
    expect(find.text('服务器'), findsOneWidget);
    expect(find.text('位置'), findsOneWidget);
    await capture(tester, boundary, 'menu-organizations-wpf-structure');
    final avatar = find.text('远航者 · 你');
    await tester.tap(avatar, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(profiles, isEmpty);
    await tester.tap(find.text('查看个人页面'));
    await tester.pumpAndSettle();
    expect(profiles, ['om1']);
    await tester.tap(avatar);
    await tester.pumpAndSettle();
    expect(profiles, ['om1', 'om1']);
    expect(find.text('查看个人页面'), findsNothing);
    await tester.enterText(find.byType(TextField), '北辰');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(actions, ['a6:北辰']);
    await tester.tap(find.byKey(const ValueKey('menu-org-filter-online')));
    await tester.pumpAndSettle();
    expect(
      find
          .text('北辰', findRichText: false)
          .evaluate()
          .where((e) => e.widget is Text),
      hasLength(1),
    );
    expect(find.text('回声'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('compact and enlarged text retain all fields without overflow', (
    tester,
  ) async {
    for (final scale in [1.0, 2.0]) {
      size(tester, const Size(320, 240));
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: MenuOrganizationsPanel(
              view: MenuFeatureView.parse(fixture()),
              onAction: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -2500),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}

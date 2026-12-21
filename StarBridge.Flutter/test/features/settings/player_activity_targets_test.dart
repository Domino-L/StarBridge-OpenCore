import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/settings/notification_save_queue.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/settings/player_activity_controller.dart';
import 'package:starbridge_flutter/features/settings/player_activity_dialog.dart';

import '../friends/social_layout_test.dart' show app, size, loadFonts;
import 'player_activity_test.dart' as legacy show data, app;

class _Host {
  _Host({bool allAdded = false, bool directory = true}) {
    final defaults = PlayerActivityValue.parse({
      ...legacy.data(),
      'scope': 4,
      'notifyOfficialFleetActivity': true,
    }).settings;
    value = {
      ...legacy.data(),
      'scope': 4,
      'notifyOfficialFleetActivity': true,
      'targetRules': [
        for (final row in defaults.rows) row.toJson(),
        if (allAdded)
          for (final kind in [
            ActivityTargetKind.organization,
            ActivityTargetKind.person,
          ])
            for (var i = 1; i <= 100; i++)
              ActivityTargetRule(
                kind,
                id: '$i',
                enabled: true,
                events: defaults.legacyEvents,
              ).toJson(),
      ],
      if (directory)
        'directory': {
          'organizations': [
            for (var i = 1; i <= 100; i++)
              {
                'id': '$i',
                'name': '组织 $i',
                'memberCount': 100 + i,
                'code': 'Tag-$i',
              },
          ],
          'friends': [
            for (var i = 1; i <= 100; i++) {'id': '$i', 'name': '好友 $i'},
          ],
        },
    };
  }
  late Map<String, Object?> value;
  final writes = <Map<String, Object?>>[];
  bool fail = false;
  int reads = 0;
  late final controller = PlayerActivityController(
    (name, payload) async {
      if (name == 'playerActivity.read') {
        reads++;
        expect(payload, {
          'schemaVersion': 1,
          'includeTargetRules': true,
          'includeOfficialFleetActivity': true,
        });
      } else {
        expect(name, 'playerActivity.save');
        expect(payload['expectedRevision'], value['revision']);
        writes.add(payload);
        if (fail) throw StateError('save failed');
        value = {
          ...value,
          ...payload,
          'revision': writes.length.toString().padLeft(64, '0'),
        }..remove('expectedRevision');
      }
      return jsonDecode(jsonEncode(value)) as Map<String, Object?>;
    },
    generation: () => 1,
    supportsOfficialFleet: () => true,
    supportsTargets: () => true,
  );
  List<ActivityTargetRule> get rows => controller.current!.settings.rows;
}

Future<_Host> _mount(
  WidgetTester t, {
  bool allAdded = false,
  bool directory = true,
}) async {
  size(t, const Size(760, 1000));
  final host = _Host(allAdded: allAdded, directory: directory);
  addTearDown(host.controller.dispose);
  await t.pumpWidget(
    app(
      NotificationSaveFrame(
        owner: host,
        child: PlayerActivityConnectedPanel(
          controller: host.controller,
          showClose: false,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(host.writes, isEmpty);
  return host;
}

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> click(WidgetTester t, String label) =>
    tap(t, find.text(label).last);

void main() {
  setUpAll(loadFonts);
  test(
    'schema 1 migrates scopes and events and keeps the global fields',
    () async {
      final old = PlayerActivityValue.parse({...legacy.data(), 'scope': 3})
          .settings;
      expect(old.targetRules, isNull);
      expect(old.rows.map((r) => r.kind), [
        ActivityTargetKind.allFriends,
        ActivityTargetKind.allOrganizations,
        ActivityTargetKind.currentRoom,
      ]);
      expect(old.rows.map((r) => r.enabled), [false, true, true]);
      for (final row in old.rows) {
        expect(row.events, {ActivityEvent.online, ActivityEvent.startedGame});
      }
      final host = _Host();
      addTearDown(host.controller.dispose);
      expect(await host.controller.refresh(), isTrue);
      final current = host.controller.current!.settings;
      final next = current.withRows([
        current.rows.first.copyWith(
          enabled: false,
          events: {ActivityEvent.offline},
        ),
        ...current.rows.skip(1),
      ]);
      expect(await host.controller.save(next, 2), isTrue);
      final save = host.writes.single;
      expect(save['scope'], 0);
      expect(save['notifyOfficialFleetActivity'], true);
      expect(save['online'], true);
      expect(save['offline'], false);
      expect(save['startedGame'], true);
      expect(save['stoppedGame'], false);
      expect(save.containsKey('directory'), false);
      expect(host.rows.first.events, {ActivityEvent.offline});
      expect(host.rows[1].events, old.legacyEvents);
      expect(host.rows.map((r) => r.toJson()), save['targetRules']);
    },
  );

  testWidgets(
    'one expanded row, independent chips, switches and immediate receipts',
    (t) async {
      final host = await _mount(t);
      expect(find.text('100 人 · 上线、开始游戏时提醒'), findsOneWidget);
      expect(find.text('主舰队成员'), findsOneWidget);
      expect(find.text('什么时候弹出'), findsOneWidget);
      await click(t, '所有好友');
      expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(4));
      // The event checkboxes sit under the row title, not against the card.
      final title = t.getRect(find.text('所有好友').last);
      final box = t.getRect(
        find.byKey(const Key('notification-activity-friends-online')),
      );
      expect(box.center.dx - 9, closeTo(title.left, 3));
      final label = t.getRect(find.text('上线').last);
      expect(label.left, greaterThan(box.center.dx + 9));
      await click(t, '离线');
      expect(host.writes, hasLength(1));
      expect(host.rows.first.events, contains(ActivityEvent.offline));
      expect(host.rows[1].events, isNot(contains(ActivityEvent.offline)));
      expect(find.text('100 人 · 上线、离线、开始游戏时提醒'), findsOneWidget);
      await click(t, '所有组织成员');
      expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(4));
      await tap(t, find.byKey(const Key('notification-activity-fleet')));
      expect(host.writes.last['scope'], 6);
      await tap(t, find.widgetWithText(StarBridgeCheckboxTile, '上线'));
      expect(host.rows[1].events, {ActivityEvent.startedGame});
      expect(host.rows.first.events, contains(ActivityEvent.online));
      await click(t, '所有组织成员');
      expect(find.byType(StarBridgeCheckboxTile), findsNothing);
      await tap(
        t,
        find.byKey(const Key('notification-activity-official-fleet')),
      );
      expect(host.writes.last['notifyOfficialFleetActivity'], false);
      expect(host.writes, hasLength(4));
    },
  );

  testWidgets(
    'organization picker searches codes and names, pages, adds twice and removes',
    (t) async {
      final host = await _mount(t);
      await click(t, '添加组织');
      expect(find.text('第 1–8 个，共 100 个'), findsOneWidget);
      expect(find.text('添加'), findsNWidgets(8));
      await click(t, '下一页');
      expect(find.text('2 / 13'), findsOneWidget);
      expect(find.text('组织 9'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'tag-100');
      await t.pumpAndSettle();
      expect(find.text('第 1–1 个，共 1 个'), findsOneWidget);
      await click(t, '添加');
      expect(host.writes, hasLength(1));
      expect(find.text('200 人 · 已添加'), findsOneWidget);
      expect(find.text('添加'), findsNothing);
      await t.enterText(find.byType(TextField), '组织 99');
      await t.pumpAndSettle();
      await click(t, '添加');
      expect(host.writes, hasLength(2));
      await click(t, '完成');
      expect(find.text('其余 98 个组织 · 不提醒'), findsOneWidget);
      expect(find.text('组织 · 200 人 · 上线、开始游戏时提醒'), findsOneWidget);
      await click(t, '组织 100');
      await click(t, '结束游戏');
      expect(host.rows[3].events, contains(ActivityEvent.stoppedGame));
      expect(host.rows[4].events, isNot(contains(ActivityEvent.stoppedGame)));
      await click(t, '移除');
      expect(find.text('其余 99 个组织 · 不提醒'), findsOneWidget);
      expect(host.writes, hasLength(4));
      await click(t, '添加组织');
      await t.enterText(find.byType(TextField), 'tag-99');
      await t.pumpAndSettle();
      expect(find.textContaining('已添加'), findsOneWidget);
      expect(find.text('添加'), findsNothing);
      await click(t, '完成');
    },
  );

  testWidgets('100 friends, current room singleton and removal', (t) async {
    final host = await _mount(t);
    await click(t, '当前房间成员');
    expect(find.text('当前房间成员'), findsOneWidget);
    expect(host.writes.single['scope'], 5);
    await click(t, '添加好友');
    await click(t, '下一页');
    expect(find.text('第 9–16 个，共 100 个'), findsOneWidget);
    await click(t, '上一页');
    await t.enterText(find.byType(TextField), '好友 100');
    await t.pumpAndSettle();
    await click(t, '添加');
    expect(find.text('好友 · 已添加'), findsOneWidget);
    await click(t, '完成');
    expect(host.rows.last.identity, (ActivityTargetKind.person, '100'));
    await click(t, '好友 100');
    await tap(t, find.byKey(const Key('notification-activity-person-100')));
    expect(host.rows.last.enabled, isFalse);
    await click(t, '移除');
    await click(t, '当前房间成员');
    await click(t, '移除');
    expect(host.rows, hasLength(3));
    expect(host.writes.last['scope'], 4);
    expect(host.writes, hasLength(5));
    await click(t, '当前房间成员');
    expect(host.rows.last.kind, ActivityTargetKind.currentRoom);
  });

  testWidgets('100 + 100 added rows can reach and edit the last row', (
    t,
  ) async {
    final host = await _mount(t, allAdded: true);
    expect(find.text('其余 0 个组织 · 不提醒'), findsOneWidget);
    expect(find.text('组织 100'), findsOneWidget);
    await click(t, '好友 100');
    await click(t, '结束游戏');
    expect(host.rows, hasLength(203));
    expect(host.rows.last.events, contains(ActivityEvent.stoppedGame));
    expect(host.rows[102].events, isNot(contains(ActivityEvent.stoppedGame)));
    await click(t, '添加好友');
    expect(find.text('好友 · 已添加'), findsNWidgets(8));
    expect(find.text('添加'), findsNothing);
    await click(t, '完成');
  });

  testWidgets(
    'missing lists disable picking, reload and failure do not invent a saved rule',
    (t) async {
      final host = await _mount(t, directory: false);
      expect(find.textContaining('组织和好友名单暂时读不到'), findsOneWidget);
      host.value['directory'] = _Host().value['directory'];
      await click(t, '刷新名单');
      expect(host.reads, 2);
      host.fail = true;
      await click(t, '添加组织');
      await tap(t, find.text('添加').first);
      expect(find.text('重新读取'), findsOneWidget);
      expect(host.rows, hasLength(3));
      expect(host.writes, hasLength(1));
    },
  );

  for (final (locale, title, button, search, done) in [
    (
      const Locale('en', 'US'),
      'All friends',
      'Add organization',
      'Search by organization name or code',
      'Done',
    ),
    (const Locale('zh', 'TW'), '所有好友', '新增組織', '搜尋組織名稱或代號', '完成'),
  ]) {
    testWidgets('narrow localized rules and picker $locale', (t) async {
      size(t, const Size(390, 700));
      final host = _Host();
      addTearDown(host.controller.dispose);
      await t.pumpWidget(legacy.app(host.controller, locale: locale));
      await t.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await click(t, button);
      expect(find.text(search), findsOneWidget);
      await click(t, done);
      expect(t.takeException(), isNull);
    });
  }
}

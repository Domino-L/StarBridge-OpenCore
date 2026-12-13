import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_time.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart'
    show activityInvalidatedEvent;

import '../../_support/official_fleet_motion_helpers.dart' show loadFonts;
import '../../_support/organization_activity_menu.dart';
import '../../_support/organization_activity_visibility.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

part 'organization_activity_schedule_cases.dart';

const _longOption = '一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十';

Map<String, Object?> _longPoll(int count, {bool voted = false}) {
  final fixture = pollFixture(count: count, voted: voted, names: true);
  final options = fixture['options']! as List<Map<String, Object?>>;
  for (final (index, option) in options.indexed) {
    option['label'] = _longOption;
    option['voteCount'] = index == 0 ? 128 : 12;
  }
  return fixture;
}

Future<Finder> _openCompose(WidgetTester tester) async {
  final create = find.byKey(const Key('activity-create-poll'));
  await reveal(tester, create);
  expect(create.hitTestable(), findsOneWidget);
  await tester.tap(create);
  await _settle(tester);
  return find.byKey(const Key('poll-compose'));
}

Finder _dialogSurface(Finder dialog) => inside(
  dialog,
  find.byWidgetPredicate(
    (widget) => widget is Material && widget.type == MaterialType.card,
  ),
).first;

Future<void> _checkCompose(WidgetTester tester, Finder dialog) async {
  final surface = _dialogSurface(dialog);
  for (final label in ['发起投票', '标题', '普通投票', '只显示票数', '自定义']) {
    await expectPaintedText(tester, surface, label);
  }
  Future<void> checkActions() async {
    final submit = inside(dialog, find.byKey(const Key('poll-compose-submit')));
    final cancel = buttonFor(inside(dialog, find.text('取消')));
    for (final (button, label) in [(submit, '发起投票'), (cancel, '取消')]) {
      await expectReachable(tester, button);
      await expectPaintedText(tester, button, label);
    }
  }

  for (var i = 2; i < 6; i++) {
    final button = buttonFor(inside(dialog, find.text('＋ 加一个选项')));
    await expectReachable(tester, button);
    await tester.tap(button);
    await tester.pump();
  }
  final fields = inside(dialog, find.byType(TextFormField));
  expect(fields, findsNWidgets(7)); // Title and six option fields.
  for (var i = 1; i <= 6; i++) {
    final field = fields.at(i);
    await reveal(tester, field);
    expect(field.hitTestable(), findsOneWidget);
    await tester.enterText(field, _longOption);
    expect(
      tester
          .widget<EditableText>(inside(field, find.byType(EditableText)))
          .controller
          .text,
      _longOption,
    );
    await expectFieldText(tester, field, dialog);
    final remove = inside(dialog, find.text('×')).at(i - 1);
    await expectPaintedText(tester, buttonFor(remove), '×');
  }
  expect(inside(dialog, find.text('最多 6 个')), findsOneWidget);
  await checkActions();
  final schedule = inside(
    dialog,
    find.byKey(const Key('poll-compose-类型-true')),
  );
  await reveal(tester, schedule);
  expect(schedule.hitTestable(), findsOneWidget);
  await tester.tap(schedule);
  await tester.pump();
  final zone = inside(dialog, find.byKey(const Key('poll-compose-zone')));
  await reveal(tester, zone);
  expect(zone.hitTestable(), findsOneWidget);
  for (final label in ['开始日期和时间', '结束时间']) {
    final rows = inside(dialog, find.text(label));
    expect(rows, findsNWidgets(6));
    for (var i = 0; i < 6; i++) {
      final button = buttonFor(rows.at(i));
      await expectReachable(tester, button);
      await expectPaintedText(tester, button, label);
    }
  }
  await checkActions();
}

const _announcement = (
  title: 'Fleet briefing',
  body: 'Bring a ship',
  attribution: 'Peregrine',
  open: null,
);

void main() {
  setUpAll(loadFonts);
  _scheduleCases();

  for (final overlay in [false, true]) {
    for (final width in [1600.0, 1100.0, overlay ? 900.0 : 760.0]) {
      for (final stageCount in [2, 4, 6]) {
        for (final shelfCount in [2, 6]) {
          testWidgets(
            'activity text and controls are visible at $width, overlay=$overlay, stage=$stageCount, shelf=$shelfCount',
            (tester) async {
              final viewport = Size(
                width,
                overlay ? (width == 900 ? 600 : 880) : 1100,
              );
              size(tester, viewport);
              const target = (type: 'COMMUNITY', id: 'Example');
              const shelfId = 'bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb';
              final wire = ActivityWire()
                ..organizations = [
                  pollOrganization(target.type, target.id, [
                    _longPoll(stageCount, voted: true),
                    {
                      ..._longPoll(shelfCount),
                      'pollId': shelfId,
                      'title': '本周去哪儿？',
                    },
                  ]),
                ];
              final page = OrganizationActivityPage(
                title: '星海舰桥',
                session: wire.session,
                target: target,
              );
              final navigator = GlobalKey<NavigatorState>();
              final menu = overlay ? menuActivityController(viewport) : null;
              if (menu != null) addTearDown(menu.dispose);
              await tester.pumpWidget(
                scopedApp(
                  menu == null
                      ? page
                      : menuActivityOverlay(page, menu, navigator),
                  InteractionSuite.standard,
                ),
              );
              await _settle(tester);
              if (menu != null) {
                expect(
                  tester.getSize(find.byKey(navigator)),
                  Size(width, width == 900 ? 528 : 688),
                );
              }
              expect(tester.takeException(), isNull);
              // D204: the organisation's name heads the page.
              expect(find.text('星海舰桥'), findsOneWidget);
              expect(_longOption.characters.length, 40);

              for (final (isStage, id, count, title) in [
                (true, pollId, stageCount, '周末打哪个？'),
                (false, shelfId, shelfCount, '本周去哪儿？'),
              ]) {
                final section = find.byKey(
                  ValueKey('poll-${isStage ? 'stage' : 'shelf'}:$id'),
                );
                await expectPaintedText(tester, section, title);
                final fallback = inside(
                  section,
                  find.text('还有 ${count - 1} 个选项 · 点开看'),
                );
                final visibleCount = !isStage && fallback.evaluate().isNotEmpty
                    ? 1
                    : count;
                if (visibleCount == 1) {
                  await expectReachable(tester, buttonFor(fallback));
                  await expectPaintedText(
                    tester,
                    section,
                    '还有 ${count - 1} 个选项 · 点开看',
                  );
                }
                final heights = <double>[];
                for (var index = 0; index < count; index++) {
                  final tile = inside(
                    section,
                    find.byKey(ValueKey('poll-option:option-$index')),
                  );
                  if (index >= visibleCount) {
                    expect(tile, findsNothing);
                    continue;
                  }
                  final button = inside(
                    tile,
                    find.byKey(ValueKey('poll-vote:option-$index')),
                  );
                  final selected = isStage && index == 1;
                  await expectPaintedText(
                    tester,
                    tile,
                    _longOption,
                    visiblePrefix: '一二',
                    lineLimit: isStage ? 2 : 1,
                  );
                  await expectPaintedText(
                    tester,
                    tile,
                    index == 0 ? '128 票 · 领先' : '12 票',
                    singleLine: true,
                  );
                  await expectPaintedText(
                    tester,
                    tile,
                    selected ? '已投' : '投给它',
                  );
                  if (selected) {
                    expect(
                      tester.widget<ButtonStyleButton>(button).onPressed,
                      isNull,
                    );
                  } else {
                    await expectReachable(tester, button);
                  }
                  heights.add(tester.getSize(tile).height);
                }
                if (isStage) {
                  expect(heights, everyElement(closeTo(heights.first, .01)));
                }
              }
              final dialog = await _openCompose(tester);
              await _checkCompose(tester, dialog);
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
              await tester.runAsync(wire.session.close);
            },
          );
        }
      }
    }
  }

  for (final overlay in [false, true]) {
    testWidgets(
      'open poll compose follows live navigator resize, overlay=$overlay',
      (tester) async {
        const wide = Size(1600, 900);
        final narrow = Size(overlay ? 900 : 760, 600);
        size(tester, wide);
        final wire = ActivityWire()
          ..organizations = [pollOrganization('COMMUNITY', 'Example', [])];
        final page = OrganizationActivityPage(
          title: '星海舰桥',
          session: wire.session,
          target: (type: 'COMMUNITY', id: 'Example'),
        );
        final navigator = GlobalKey<NavigatorState>();
        final menu = overlay ? menuActivityController(wide) : null;
        if (menu != null) addTearDown(menu.dispose);
        await tester.pumpWidget(
          scopedApp(
            menu == null ? page : menuActivityOverlay(page, menu, navigator),
            InteractionSuite.standard,
          ),
        );
        await _settle(tester);
        final dialog = await _openCompose(tester);
        final surface = _dialogSurface(dialog);
        final field = find.byKey(const Key('poll-compose-title'));
        await reveal(tester, field);
        await tester.enterText(field, _longOption);
        double? fieldFont() => tester
            .widget<TextField>(inside(field, find.byType(TextField)))
            .style
            ?.fontSize;
        expect(tester.getSize(surface).width, closeTo(1100, .01));
        expect(fieldFont(), 18.5);
        menu?.recover('officialFleet', narrow);
        tester.view.physicalSize = narrow;
        await _settle(tester);
        final bounds = tester.getRect(surface);
        expect(bounds.width, closeTo(overlay ? 808 : 680, .01));
        expect(bounds.left, greaterThanOrEqualTo(40));
        expect(bounds.right, lessThanOrEqualTo(narrow.width - 40));
        expect(fieldFont(), 14);
        expect(
          tester
              .widget<TextField>(inside(field, find.byType(TextField)))
              .controller!
              .text,
          _longOption,
        );
        await expectReachable(
          tester,
          find.byKey(const Key('poll-compose-submit')),
        );
        await expectReachable(
          tester,
          buttonFor(inside(dialog, find.text('取消'))),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(wire.session.close);
      },
    );
  }

  for (final (width, layout) in const [
    (1280.0, 'wide'),
    (1000.0, 'compact'),
    (760.0, 'stacked'),
  ]) {
    testWidgets('empty activity page uses $layout layout', (tester) async {
      size(tester, Size(width, 700));
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [pollOrganization('COMMUNITY', 'Example', [])];
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: 'Test community',
            session: wire.session,
            target: (type: 'COMMUNITY', id: 'Example'),
          ),
          InteractionSuite.standard,
        ),
      );
      await _settle(tester);
      expect(find.byKey(Key('activity-layout-$layout')), findsOneWidget);
      expect(find.text('这个组织还没有活动'), findsOneWidget);
      expect(find.byKey(const Key('activity-shelf-schedule')), findsOneWidget);
      expect(find.byKey(const Key('activity-shelf-poll')), findsOneWidget);
      final schedule = find.byKey(const Key('activity-shelf-schedule'));
      final poll = find.byKey(const Key('activity-shelf-poll'));
      expect(
        tester.getTopLeft(schedule).dy,
        lessThan(tester.getTopLeft(poll).dy),
      );
      // D204: today's sign lives on the home page, never on this page.
      expect(find.byKey(const Key('activity-shelf-fortune')), findsNothing);
      expect(find.byKey(const Key('activity-directory-fortune')), findsNothing);
      expect(
        tester.getTopLeft(find.text('这个组织还没有活动')).dy -
            tester
                .getTopLeft(find.byKey(const Key('organization-activity-page')))
                .dy,
        lessThan(120),
      );
      final create = find.byKey(const Key('activity-create-poll'));
      final history = find.byKey(const Key('activity-all-polls'));
      final colors = tester.element(create).tokens.colors;
      for (final entry in [create, history]) {
        final button = tester.widget<TextButton>(entry);
        expect(button.onPressed, isNotNull);
        final style = button.style!;
        expect(style.foregroundColor!.resolve({}), colors.textPrimary);
        expect(style.textStyle!.resolve({})!.fontWeight, FontWeight.w600);
      }
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => wire.session.close());
    });
  }

  testWidgets('announcement is featured and opens the shared history', (
    tester,
  ) async {
    size(tester, const Size(1280, 700));
    var opened = false;
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityPage(
          title: 'Fleet',
          announcement: _announcement,
          history: () => opened = true,
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    expect(find.text('Fleet briefing'), findsOneWidget);
    final body = tester.widget<Text>(find.text('Bring a ship'));
    expect(body.maxLines, isNull);
    expect(
      find.byKey(const Key('activity-announcement-body-toggle')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const Key('community-announcement-history-entry')),
    );
    expect(opened, isTrue);
  });

  for (final (width, layout) in const [
    (1450.0, 'wide'),
    (1000.0, 'compact'),
    (760.0, 'stacked'),
  ]) {
    testWidgets('rally and today poll precede the openable notice in $layout', (
      tester,
    ) async {
      size(tester, Size(width, 1100));
      final now = DateTime(2030, 5, 10, 12);
      final today = now.add(const Duration(hours: 4));
      var opened = 0;
      final wire = ActivityWire()
        ..organizations = [
          {
            ...pollOrganization('COMMUNITY', 'Example', [
              pollFixture(closesAt: now.add(const Duration(days: 2))),
              {
                ...pollFixture(closesAt: today),
                'pollId': 'today',
                'title': 'Closes today',
              },
            ]),
            'serverTime': now.toUtc().toIso8601String(),
          },
        ];
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: 'Fixture',
            rally: const Text('Rally stage'),
            announcement: (
              title: _announcement.title,
              body: _announcement.body,
              attribution: _announcement.attribution,
              open: () => opened++,
            ),
            session: wire.session,
            target: (type: 'COMMUNITY', id: 'Example'),
          ),
          InteractionSuite.standard,
        ),
      );
      await _settle(tester);
      expect(
        tester.getTopLeft(find.text('Closes today')).dy,
        lessThan(tester.getTopLeft(find.text('周末打哪个？')).dy),
      );
      await tester.tap(find.text('周末打哪个？'));
      await _settle(tester);
      expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
      expect(find.byKey(ValueKey('poll-shelf:$pollId')), findsNothing);
      final rally = find.text('Rally stage');
      final poll = find.byKey(const ValueKey('poll-shelf:today'));
      expect(rally, findsOneWidget);
      expect(poll, findsOneWidget);
      expect(tester.getTopLeft(rally).dy, lessThan(tester.getTopLeft(poll).dy));
      final notice = find.byKey(const Key('activity-shelf-announcement'));
      final directory = find.byKey(
        const Key('activity-directory-announcement'),
      );
      expect(find.text('Fleet briefing'), findsOneWidget);
      if (layout == 'compact') {
        expect(notice, findsNothing);
        expect(directory, findsOneWidget);
        await tester.tap(directory);
      } else {
        expect(directory, findsNothing);
        expect(notice, findsOneWidget);
        expect(
          tester.getTopLeft(poll).dy,
          lessThan(tester.getTopLeft(notice).dy),
        );
        await tester.ensureVisible(notice);
        await tester.tap(notice);
      }
      expect(opened, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(wire.session.close);
    });
  }

  testWidgets('rally keeps later polls and the notice reachable', (
    tester,
  ) async {
    size(tester, const Size(1280, 850));
    final later = DateTime.now().add(const Duration(days: 2));
    final wire = ActivityWire()
      ..organizations = [
        pollOrganization('COMMUNITY', 'Example', [
          pollFixture(closesAt: later),
          {
            ...pollFixture(closesAt: later),
            'pollId': 'late-2',
            'title': 'Late 2',
          },
          {
            ...pollFixture(closesAt: later),
            'pollId': 'late-3',
            'title': 'Late 3',
          },
          {
            ...pollFixture(closesAt: later),
            'pollId': 'late-4',
            'title': 'Late 4',
          },
        ]),
      ];
    var opened = 0;
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityPage(
          title: 'Fleet',
          announcement: (
            title: _announcement.title,
            body: _announcement.body,
            attribution: _announcement.attribution,
            open: () => opened++,
          ),
          rally: const Text('Rally stage'),
          session: wire.session,
          target: const (type: 'COMMUNITY', id: 'Example'),
        ),
        InteractionSuite.standard,
      ),
    );
    await _settle(tester);
    expect(find.text('Rally stage'), findsOneWidget);
    expect(find.byKey(const Key('activity-shelf-poll')), findsNothing);
    for (final id in [pollId, 'late-2', 'late-3']) {
      expect(find.byKey(ValueKey('poll-shelf:$id')), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('activity-directory-announcement')));
    expect(opened, 1);
    await tester.tap(find.byKey(const Key('activity-directory-poll:late-4')));
    await _settle(tester);
    expect(find.byKey(const Key('poll-stage:late-4')), findsOneWidget);
    expect(
      find.byKey(const Key('activity-directory-poll:late-4')),
      findsNothing,
    );
    expect(find.byKey(const Key('poll-shelf:late-4')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(wire.session.close);
  });

  for (final (error, text, retry) in const [
    ('activities.unavailable', '活动暂时不可用', false),
    ('activities.staleScope', '活动暂时不可用', true),
    ('activities.upgradeRequired', '活动需要更新后才能用', false),
  ]) {
    testWidgets(
      '$error uses an empty glass panel and the expected retry action',
      (tester) async {
        final wire = ActivityWire()..readError = error;
        var openedHistory = false;
        size(tester, const Size(1280, 700));
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityPage(
              title: 'Fleet',
              session: wire.session,
              target: (type: 'OFFICIAL_FLEET', id: '9'),
              history: () => openedHistory = true,
              rallyFallback: const Text('Existing rally entry'),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pump();
        await _settle(tester);
        expect(find.text(text), findsOneWidget);
        // Each shelf keeps its place and names the real reason.
        expect(
          find.descendant(
            of: find.byKey(const Key('activity-shelf-failure-schedule')),
            matching: find.textContaining(text),
          ),
          findsOneWidget,
        );
        expect(find.text('Existing rally entry'), findsOneWidget);
        await tester.tap(find.text('全部公告 ›'));
        expect(openedHistory, isTrue);
        final stale = error == 'activities.staleScope';
        if (stale) {
          expect(find.text('稍后会自动重试'), findsNothing);
          await tester.pump(const Duration(minutes: 1));
          expect(wire.reads, hasLength(2));
        }
        final retryButton = find.byKey(const Key('activity-retry'));
        expect(retryButton, retry ? findsOneWidget : findsNothing);
        if (retry) {
          wire.readError = null;
          await tester.tap(retryButton);
          await _settle(tester);
          expect(wire.reads, hasLength(stale ? 3 : 2));
          // User D52: ready without the schedule capability shows only the
          // static "日程 · 即将开放" row, with nothing to open.
          final schedule = find.byKey(const Key('activity-shelf-schedule'));
          expect(schedule, findsOneWidget);
          expect(
            find.descendant(of: schedule, matching: find.text('即将开放')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: schedule,
              matching: find.byType(ButtonStyleButton),
            ),
            findsNothing,
          );
        }
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => wire.session.close());
      },
    );
  }

  testWidgets('a failed read keeps the announcement and moves its retry', (
    tester,
  ) async {
    final wire = ActivityWire()..hold = true;
    size(tester, const Size(1280, 700));
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityPage(
          title: 'Community',
          session: wire.session,
          target: (type: 'COMMUNITY', id: 'EXAMPLE'),
          announcement: _announcement,
          history: () {},
          announcementAction: const Text('发布新公告'),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    Finder shelf(String state, String id) =>
        find.byKey(ValueKey('activity-shelf-$state-$id'));
    // Pending: the announcement stays and each shelf breathes in its place.
    expect(find.text('Fleet briefing'), findsOneWidget);
    for (final id in ['schedule', 'poll']) {
      expect(shelf('skeleton', id), findsOneWidget);
      expect(shelf('failure', id), findsNothing);
    }
    wire.hold = false;
    wire.retryAfterSeconds = 4;
    wire.finish(wire.reads.single, error: 'activities.readBudgetExceeded');
    await _settle(tester);
    expect(find.text('Fleet briefing'), findsOneWidget);
    expect(find.text('Bring a ship'), findsOneWidget);
    expect(find.text('发布新公告'), findsOneWidget);
    expect(find.text('暂时不可用'), findsNothing, reason: 'the real reason');
    expect(shelf('failure', 'schedule'), findsOneWidget);
    expect(
      find.descendant(
        of: shelf('failure', 'schedule'),
        matching: find.text('没读到：刚刚读过，4 秒后自动刷新'),
      ),
      findsOneWidget,
    );
    final retry = find.byKey(const ValueKey('activity-retry-schedule'));
    expect(retry, findsOneWidget);
    expect(find.byKey(const Key('activity-retry')), findsNothing);
    wire.readError = null;
    await tester.tap(retry);
    expect(wire.reads, hasLength(1));
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    expect(wire.reads, hasLength(2));
    expect(shelf('failure', 'schedule'), findsNothing);
    expect(find.text('Fleet briefing'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => wire.session.close());
  });

  for (final code in ['activities.unavailable', 'activities.upgradeRequired']) {
    for (final type in ['OFFICIAL_FLEET', 'COMMUNITY']) {
      testWidgets('$type ready to $code removes the poll controls', (
        tester,
      ) async {
        final wire = ActivityWire()
          ..organizations = [
            pollOrganization(type, 'Example', [pollFixture()]),
          ];
        size(tester, const Size(1280, 700));
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityPage(
              title: 'Fixture',
              session: wire.session,
              target: (type: type, id: 'Example'),
            ),
            InteractionSuite.standard,
          ),
        );
        await _settle(tester);
        expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
        final schedule = find.byKey(const Key('activity-shelf-schedule'));
        expect(inside(schedule, find.text('日程')), findsOneWidget);
        expect(inside(schedule, find.text('即将开放')), findsOneWidget);
        // D204: tapping only shows a note in place; no button, no request.
        expect(inside(schedule, find.byType(ButtonStyleButton)), findsNothing);
        expect(find.byKey(const Key('activity-shelf-poll')), findsNothing);
        expect(find.byKey(const Key('activity-shelf-fortune')), findsNothing);
        wire.readError = code;
        wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
        await _settle(tester);
        for (final key in [
          'poll-stage:$pollId',
          'activity-create-poll',
          'activity-all-polls',
          'poll-reminder',
        ]) {
          expect(find.byKey(ValueKey(key)), findsNothing);
        }
        // The poll row stays with the reason and no create action.
        final poll = find.byKey(const ValueKey('activity-shelf-failure-poll'));
        expect(inside(poll, find.textContaining('没读到：')), findsOneWidget);
        expect(inside(poll, find.text('发起投票 ›')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => wire.session.close());
      });
    }
  }

  test('activity source does not introduce a realtime backdrop filter', () {
    for (final name in ['page', 'layout', 'frost']) {
      final source = File(
        'lib/features/common/organization_activity_$name.dart',
      ).readAsStringSync();
      expect(source, isNot(contains('BackdropFilter')));
    }
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart'
    show activityInvalidatedEvent;
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_activity_visibility.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import 'organization_event_history_cases.dart';

void _receipt(ActivityWire wire, BridgeEnvelope request, {int revision = 2}) {
  wire.reply(request, {
    'eventId': eventId,
    'operationId': request.payload['operationId'],
    'eventRevision': revision,
    'status': 'SCHEDULED',
  });
}

void main() {
  for (final (editing, height) in [
    (false, 1000.0),
    (true, 1000.0),
    (false, 640.0),
  ]) {
    testWidgets(
      'signup deadline stays above the footer: edit=$editing height=$height',
      (tester) async {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [
            eventOrganization(
              events: [
                eventFixture(closes: eventNow.add(const Duration(minutes: 75))),
              ],
            ),
          ];
        await mountEventActivity(tester, wire, viewport: Size(1600, height));
        await tapEventActivity(
          tester,
          editing ? 'activity-event-edit' : 'activity-create-event',
        );

        final form = find.byKey(const Key('event-compose-form-scroll'));
        final footer = find.byKey(const Key('event-compose-footer'));
        final scroll = tester
            .state<ScrollableState>(inside(form, find.byType(Scrollable)).first)
            .position;
        void expectVisible(Finder field, String label) {
          final box = tester.renderObject<RenderBox>(field);
          expectInsideAllClips(
            box,
            box.paintBounds.deflate(.5),
            tester.getRect(form).inflate(.5),
            label,
          );
          expect(
            tester.getRect(field).bottom,
            lessThan(tester.getRect(footer).top),
          );
        }

        if (!editing) {
          const key = 'poll-compose-event-deadline-_Deadline.custom';
          final custom = find.byKey(const ValueKey(key));
          if (height == 1000) {
            expect(scroll.maxScrollExtent, 0);
            expectVisible(custom, '自定义');
            await tester.tap(custom);
            await tester.pumpAndSettle();
          } else {
            // ensureVisible does not move the dialog's own form scroll here.
            scroll.jumpTo(scroll.maxScrollExtent);
            await tester.pumpAndSettle();
            await tester.tap(custom);
            await tester.pumpAndSettle();
          }
        }

        if (height == 1000) {
          expect(scroll.pixels, 0);
          expect(scroll.maxScrollExtent, 0);
        } else {
          expect(scroll.maxScrollExtent, greaterThan(0));
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(scroll.extentAfter, 0);
          final time = find.byKey(const Key('event-compose-close-time'));
          expect(
            tester.getRect(form).bottom - tester.getRect(time).bottom,
            greaterThanOrEqualTo(tester.getSize(time).height - .5),
          );
        }

        expectVisible(inside(form, find.text('报名截止')), '报名截止');
        expectVisible(
          find.byKey(const Key('event-compose-close-date')),
          '截止日期',
        );
        expectVisible(
          find.byKey(const Key('event-compose-close-time')),
          '截止时间',
        );
        await expectPaintedText(tester, form, '报名截止');
        if (height == 1000) expect(scroll.pixels, 0);
        expect(tester.takeException(), isNull);
        await closeEventActivity(tester, wire);
      },
    );
  }

  testWidgets(
    'event time menu opens at the current quarter and disables elapsed times',
    (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [eventOrganization()];
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-create-event');
      final time = find.byKey(const Key('event-compose-start-time'));
      final date = find.byKey(const Key('event-compose-start-date'));
      expect(inside(date, find.text('1月5日 周六')), findsOneWidget);
      await tapEventActivity(tester, 'event-compose-start-time');

      final current = find.byKey(const Key('event-compose-start-time-1215'));
      expect(current.hitTestable(), findsOneWidget);
      final elapsed = find.byKey(const Key('event-compose-start-time-1200'));
      expect(tester.widget<PopupMenuItem<int>>(elapsed).enabled, isFalse);
      await tester.ensureVisible(elapsed);
      await tester.tap(inside(elapsed, find.byType(Text)), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(current, findsOneWidget);

      await tapEventActivity(tester, 'event-compose-start-time-1230');
      final location = Localizations.localeOf(tester.element(time));
      final localizations = MaterialLocalizations.of(tester.element(time));
      final expected = location.languageCode == 'zh'
          ? '20:30'
          : localizations.formatTimeOfDay(
              const TimeOfDay(hour: 20, minute: 30),
            );
      expect(inside(time, find.text(expected)), findsOneWidget);
      await closeEventActivity(tester, wire);
    },
  );

  testWidgets(
    'edit validates low capacity and saves the earlier deadline without rescheduling',
    (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [eventOrganization()];
      Map<String, Object?>? saved;
      wire.other = (request) {
        if (request.name != activityEventUpdate) return;
        saved = (request.payload['command'] as Map).cast<String, Object?>();
        _receipt(wire, request);
      };
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-event-edit');
      final capacity = find.byKey(const Key('event-compose-capacity'));
      await tester.ensureVisible(capacity);
      await tester.enterText(capacity, '7');
      await tester.pumpAndSettle();
      expect(find.text('不能少于已报名的 8 人'), findsOneWidget);
      final save = find.byKey(const Key('event-compose-submit'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(capacity, '12');
      await tapEventActivity(
        tester,
        'poll-compose-event-deadline-_Deadline.halfHour',
      );
      await tapEventActivity(tester, 'event-compose-submit');
      expect(saved, {
        'eventId': eventId,
        'expectedEventRevision': 1,
        'signupClosesAt': eventNow
            .add(const Duration(minutes: 90))
            .toIso8601String(),
      });
      await closeEventActivity(tester, wire);
    },
  );

  for (final (capability, timed) in [
    (false, true),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'conversion is available only to a closed time poll with capability=$capability time=$timed',
      (tester) async {
        final wire = ActivityWire(eventCapability: capability)
          ..organizations = [
            eventOrganization(
              polls: [eventPollFixture(schedule: timed)],
              events: [],
            ),
          ];
        Map<String, Object?>? command;
        wire.other = (request) {
          if (request.name != activityEventCreate) return;
          command = (request.payload['command'] as Map).cast<String, Object?>();
          wire.organizations = [
            eventOrganization(events: [eventFixture()]),
          ];
          _receipt(wire, request);
        };
        final opening = ActivityProtocol.of(wire.session)
            .opening(target, poll: pollId, current: () => true);
        await mountEventActivity(tester, wire, opening: opening);
        final convert = find.byKey(const Key('activity-event-convert'));
        expect(convert, capability && timed ? findsOneWidget : findsNothing);
        if (capability && timed) {
          await tapEventActivity(tester, 'activity-event-convert');
          expect(
            find.byKey(const ValueKey('event-convert-slot-0')),
            findsOneWidget,
          );
          await tapEventActivity(tester, 'event-convert-slot-1');
          await tapEventActivity(tester, 'event-compose-submit');
          expect(command, {
            'fromPollId': pollId,
            'fromOptionId': 'option-1',
            'timeZone': 'Asia/Shanghai',
            'timeZoneSource': 'ORGANIZATION',
          });
        }
        expect(
          wire.requests.where((request) => request.name == activityEventSignup),
          isEmpty,
        );
        await closeEventActivity(tester, wire);
      },
    );
  }

  testWidgets('conversion sends only the edited title in overrides', (
    tester,
  ) async {
    const editedTitle = '转为联合训练';
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [
        eventOrganization(polls: [eventPollFixture()], events: []),
      ];
    wire.other = (request) {
      if (request.name == activityEventCreate) {
        wire.organizations = [
          eventOrganization(events: [eventFixture(title: editedTitle)]),
        ];
        _receipt(wire, request, revision: 1);
      }
    };
    final opening = ActivityProtocol.of(wire.session)
        .opening(target, poll: pollId, current: () => true);
    await mountEventActivity(tester, wire, opening: opening);
    await tapEventActivity(tester, 'activity-event-convert');
    final title = find.byKey(const Key('event-compose-title'));
    await tester.ensureVisible(title);
    await tester.enterText(title, editedTitle);
    await tester.pumpAndSettle();
    await tapEventActivity(tester, 'event-compose-submit');
    final create = wire.requests.singleWhere(
      (request) => request.name == activityEventCreate,
    );
    expect(create.payload['command'], {
      'fromPollId': pollId,
      'fromOptionId': 'option-0',
      'timeZone': 'Asia/Shanghai',
      'timeZoneSource': 'ORGANIZATION',
      'overrides': {'title': editedTitle},
    });
    expect(
      wire.requests.where((request) => request.name == activityEventUpdate),
      isEmpty,
    );
    expect(find.byKey(const ValueKey('event-stage:$eventId')), findsOneWidget);
    expect(find.textContaining('改期'), findsNothing);
    await closeEventActivity(tester, wire);
  });

  testWidgets('conversion without an organization zone says CREATOR', (
    tester,
  ) async {
    final organization = eventOrganization(
      polls: [eventPollFixture()],
      events: [],
    )..remove('timeZone')..remove('timeZoneOffsetMinutes');
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [organization];
    wire.other = (request) {
      if (request.name == activityEventCreate) {
        wire.organizations = [
          eventOrganization(events: [eventFixture()]),
        ];
        _receipt(wire, request, revision: 1);
      }
    };
    final opening = ActivityProtocol.of(wire.session)
        .opening(target, poll: pollId, current: () => true);
    await mountEventActivity(tester, wire, opening: opening);
    await tapEventActivity(tester, 'activity-event-convert');
    await tapEventActivity(tester, 'event-compose-submit');
    final command =
        wire.requests
                .singleWhere((request) => request.name == activityEventCreate)
                .payload['command']
            as Map;
    expect(command['timeZoneSource'], 'CREATOR');
    expect(command['timeZone'], isNot('Asia/Shanghai'));
    await closeEventActivity(tester, wire);
  });

  testWidgets(
    'full event leaves decline enabled and roster only exposes going names',
    (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(
            events: [
              {
                ...eventFixture(going: 11, names: ['曙光', '飞鸟', '银翼']),
                'declinedDisplayNames': ['不应出现在名单里的名字'],
              },
            ],
          ),
        ];
      final responses = <Object?>[];
      wire.other = (request) {
        if (request.name == activityReminderRead) {
          wire.reply(request, {'enabled': true, 'available': true});
        }
        if (request.name != activityEventSignup) return;
        final command = request.payload['command'] as Map;
        final response = command['response']! as String;
        responses.add(response);
        wire.organizations = [
          eventOrganization(
            events: [
              {
                ...eventFixture(
                  going: response == 'GOING' ? 12 : 11,
                  response: response,
                  names: ['曙光', '飞鸟', '银翼'],
                ),
                'declinedDisplayNames': ['不应出现在名单里的名字'],
              },
            ],
          ),
        ];
        _receipt(wire, request);
      };
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-event-going');
      expect(responses, ['GOING']);
      final going = tester.widget<FilledButton>(
        find.byKey(const Key('activity-event-going')),
      );
      final decline = tester.widget<OutlinedButton>(
        find.byKey(const Key('activity-event-response')),
      );
      expect(going.onPressed, isNull);
      expect(decline.onPressed, isNotNull);
      expect(find.textContaining('满员', findRichText: true), findsWidgets);
      await tapEventActivity(tester, 'activity-event-response');
      expect(responses, ['GOING', 'DECLINED']);
      expect(find.byKey(const Key('activity-event-reminder')), findsNothing);
      await tapEventActivity(tester, 'activity-event-roster');
      expect(find.text('曙光、飞鸟、银翼'), findsWidgets);
      expect(find.textContaining('不应出现在名单里的名字'), findsNothing);
      await closeEventActivity(tester, wire);
    },
  );

  testWidgets(
    'only a going viewer sees the reminder and the disabled global preference is explained',
    (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(events: [eventFixture(response: 'GOING')]),
        ];
      wire.other = (request) {
        if (request.name == activityReminderRead) {
          wire.reply(request, {'available': true, 'globalEnabled': false});
        }
      };
      await mountEventActivity(tester, wire);
      expect(find.byKey(const Key('activity-event-reminder')), findsOneWidget);
      expect(find.textContaining('设置里已关掉日程提醒'), findsOneWidget);
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('activity-event-reminder')))
            .onChanged,
        isNull,
      );
      expect(
        wire.requests.where((request) => request.name == activityReminderSet),
        isEmpty,
      );
      await closeEventActivity(tester, wire);
    },
  );

  registerEventHistoryCases();

  for (final editing in [false, true]) {
    testWidgets(
      'open schedule form can read back and retry after reconnect: editing=$editing',
      (tester) async {
        final wire = ActivityWire(eventCapability: true)
          ..connectionGeneration = 1
          ..organizations = [eventOrganization()];
        final method = editing ? activityEventUpdate : activityEventCreate;
        final writes = <BridgeEnvelope>[];
        wire.other = (request) {
          if (request.name != method) return;
          writes.add(request);
          if (writes.length == 2) _receipt(wire, request);
        };
        await mountEventActivity(tester, wire);
        await tapEventActivity(
          tester,
          editing ? 'activity-event-edit' : 'activity-create-event',
        );
        final title = find.byKey(const Key('event-compose-title'));
        await tester.ensureVisible(title);
        await tester.enterText(title, '断线期间提交的活动');
        await tapEventActivity(tester, 'event-compose-submit');
        expect(writes, hasLength(1));
        final registrations = wire.registrations.length;

        wire.connectionGeneration = 2;
        ActivityProtocol.of(wire.session).acceptConnection(2);
        void oldReceipt() => wire.reply(
          writes.first,
          const {},
          error: 'bridge.disconnected',
          activityGeneration: 1,
        );
        if (editing) {
          oldReceipt();
          await tester.pump();
        }
        wire.event(activityConnectionEvent);
        await tester.pumpAndSettle();
        expect(wire.registrations.length, greaterThan(registrations));
        expect(find.byType(Dialog), findsOneWidget);
        expect(writes, hasLength(1));
        if (!editing) oldReceipt();

        final refresh = find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(TextButton, '刷新'),
        );
        expect(refresh, findsOneWidget);
        final reads = wire.reads.length;
        await tester.ensureVisible(refresh);
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(wire.reads.length, greaterThan(reads));
        expect(writes, hasLength(1));

        final retry = find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(TextButton, '重试提交'),
        );
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(writes, hasLength(2));
        expect(writes.first.payload['operationId'], isA<String>());
        expect(
          writes.last.payload['operationId'],
          writes.first.payload['operationId'],
        );
        expect(writes.last.payload['command'], writes.first.payload['command']);
        expect(find.byType(Dialog), findsNothing);
        await closeEventActivity(tester, wire);
      },
    );
  }

  for (final (trigger, marker, block) in [
    ('activity-event-edit', '已报名 8 人 · 来不了 3 人', null),
    ('activity-event-convert', '来自投票“周末打哪个？”', 'activities.unavailable'),
    ('activity-event-roster', '曙光、流星、星云、远航', 'activities.upgradeRequired'),
    ('activity-event-manage', '确定取消', null),
  ]) {
    testWidgets(
      'open $trigger removes its contents when the event gate closes',
      (tester) async {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [
            eventOrganization(
              polls: [eventPollFixture()],
              events: [
                {
                  ...eventFixture(),
                  'canEdit': trigger != 'activity-event-manage',
                },
              ],
            ),
          ];
        final opening = trigger == 'activity-event-convert'
            ? ActivityProtocol.of(wire.session)
                  .opening(target, poll: pollId, current: () => true)
            : null;
        await mountEventActivity(tester, wire, opening: opening);
        await tapEventActivity(tester, trigger);
        expect(find.text(marker), findsOneWidget);
        if (block == null) {
          wire.session.acceptHostCapabilities(
            wire.session.hostCapabilities.where(
              (name) => name != activityEventsCapability,
            ),
          );
        } else {
          wire.readError = block;
          wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
        }
        await tester.pumpAndSettle();
        expect(find.text(marker), findsNothing);
        expect(find.text('活动暂时不可用'), findsWidgets);
        expect(find.byKey(const Key('event-compose-submit')), findsNothing);
        await closeEventActivity(tester, wire);
      },
    );
  }

  testWidgets('conversion requires a duration override for a fractional slot', (
    tester,
  ) async {
    final poll = eventPollFixture();
    final options = poll['options']! as List<Map<String, Object?>>;
    options.first['endsAt'] = DateTime.parse(options.first['endsAt']! as String)
        .add(const Duration(seconds: 30))
        .toIso8601String();
    options[1]['voteCount'] = 2;
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [
        eventOrganization(polls: [poll], events: []),
      ];
    wire.other = (request) {
      if (request.name == activityEventCreate) _receipt(wire, request);
    };
    final opening = ActivityProtocol.of(wire.session)
        .opening(target, poll: pollId, current: () => true);
    await mountEventActivity(tester, wire, opening: opening);
    await tapEventActivity(tester, 'activity-event-convert');
    final submit = find.byKey(const Key('event-compose-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    final minutes = find.byKey(const Key('event-compose-duration'));
    await tester.ensureVisible(minutes);
    await tester.enterText(minutes, '120');
    await tester.pumpAndSettle();
    await expectReachable(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final writes = wire.requests.where(
      (request) => request.name == activityEventCreate,
    );
    expect(writes, hasLength(1));
    final write = writes.single;
    expect(
      write.payload['command'],
      containsPair('overrides', {'durationMinutes': 120}),
    );
    await closeEventActivity(tester, wire);
  });
}

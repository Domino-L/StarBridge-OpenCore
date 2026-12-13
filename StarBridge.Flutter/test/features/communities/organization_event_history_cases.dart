import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_time.dart';
import 'package:starbridge_flutter/features/common/organization_poll_tile_details.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart'
    show activityInvalidatedEvent;
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/organization_activity_visibility.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const target = (type: 'COMMUNITY', id: 'Example');

Future<void> mountEventActivity(
  WidgetTester tester,
  ActivityWire wire, {
  ActivityOpening? opening,
  Size viewport = const Size(1440, 1050),
}) async {
  size(tester, viewport);
  await tester.pumpWidget(
    scopedApp(
      OrganizationActivityTime(
        offset: const Duration(hours: 8),
        child: OrganizationActivityPage(
          title: '星海舰桥',
          session: wire.session,
          target: target,
          opening: opening,
        ),
      ),
      InteractionSuite.standard,
      reduce: true,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapEventActivity(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> closeEventActivity(WidgetTester tester, ActivityWire wire) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(wire.session.close);
}

void registerEventHistoryCases() {
  testWidgets(
    'past list loads its next cursor and opens details without write controls',
    (tester) async {
      final cursor = {
        'startsAt': eventNow.toIso8601String(),
        'eventId': 'page-1',
      };
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [eventOrganization()];
      wire.readBody = (request) {
        final history = request.payload['eventHistory'];
        if (history is! Map) return null;
        return {
          'complete': true,
          'organizations': [
            eventOrganization(
              cursor: history.isEmpty ? cursor : null,
              events: [
                eventFixture(
                  id: history.isEmpty ? 'page-1' : 'page-2',
                  title: history.isEmpty ? '过去的训练' : '更早的训练',
                  capacity: 8,
                  declined: history.isEmpty ? 3 : 0,
                  starts: eventNow.subtract(
                    Duration(days: history.isEmpty ? 1 : 2),
                  ),
                ),
              ],
            ),
          ],
        };
      };
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-calendar');
      expect(find.byKey(const Key('activity-all-events-page')), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      await tapEventActivity(tester, 'activity-event-past');
      expect(find.text('过去的训练'), findsOneWidget);
      expect(
        find.text('满员 8 / 8 · 3 人来不了', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('20:00'), findsWidgets);
      await tapEventActivity(tester, 'activity-event-history-next');
      expect(wire.reads.last.payload['eventHistory'], cursor);
      expect(find.text('更早的训练'), findsOneWidget);
      expect(find.text('满员 8 / 8', findRichText: true), findsOneWidget);
      await reveal(tester, find.text('更早的训练'));
      await tester.tap(find.text('更早的训练'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      final details = find.byKey(const ValueKey('event-stage:page-2'));
      expect(details, findsOneWidget);
      expect(
        find.descendant(of: details, matching: find.textContaining('20:00')),
        findsWidgets,
      );
      for (final key in [
        'activity-event-edit',
        'activity-event-going',
        'activity-event-reminder',
      ]) {
        expect(
          find.descendant(of: details, matching: find.byKey(Key(key))),
          findsNothing,
        );
      }
      await closeEventActivity(tester, wire);
    },
  );

  testWidgets('choosing a current row puts that event on the stage', (
    tester,
  ) async {
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [
        eventOrganization(
          events: [
            eventFixture(response: 'GOING'),
            eventFixture(
              id: 'other-event',
              title: '备用训练',
              starts: eventNow.add(const Duration(hours: 4)),
            ),
          ],
        ),
      ];
    await mountEventActivity(tester, wire);
    await tapEventActivity(tester, 'activity-all-events');
    final first = find.byKey(
      const ValueKey('activity-all-events-current:event:$eventId'),
    );
    final second = find.byKey(
      const ValueKey('activity-all-events-current:event:other-event'),
    );
    // D204: no today's-sign placeholder among the current rows.
    expect(
      find.byKey(const ValueKey('activity-all-events-current:fortune')),
      findsNothing,
    );
    expect(find.byKey(const Key('activity-all-events-page')), findsOneWidget);
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));
    await tapEventActivity(
      tester,
      'activity-all-events-current:event:other-event',
    );
    expect(find.byKey(const Key('activity-all-events-page')), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(
      find.byKey(const ValueKey('event-stage:other-event')),
      findsOneWidget,
    );
    await closeEventActivity(tester, wire);
  });

  for (final (startWidth, endWidth) in [
    (1440.0, 1440.0),
    (1600.0, 760.0),
    (760.0, 1600.0),
  ]) {
    testWidgets(
      'returning from history preserves a draft and names at $startWidth → $endWidth',
      (tester) async {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [
            eventOrganization(
              polls: [
                pollFixture(
                  names: true,
                  multiple: true,
                  closesAt: eventNow.add(const Duration(hours: 1)),
                ),
              ],
            ),
          ];
        await mountEventActivity(
          tester,
          wire,
          viewport: Size(startWidth, 1050),
        );
        final stage = find.byKey(const ValueKey('poll-stage:$pollId'));
        final vote = inside(stage, find.text('选择选项'));
        await expectReachable(tester, buttonFor(vote));
        await tester.tap(vote);
        await tester.pumpAndSettle();
        final checkboxes = inside(stage, find.byType(Checkbox));
        expect(checkboxes, findsNWidgets(2));
        final checkbox = checkboxes.first;
        await reveal(tester, checkbox);
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
        const names = 'poll-names:option-0';
        await tapEventActivity(tester, names);
        final expanded = inside(stage, find.byType(PollNames));
        expect(expanded, findsOneWidget);
        expect(tester.widget<Checkbox>(checkbox).value, isTrue);
        await tapEventActivity(tester, 'activity-calendar');
        expect(stage, findsNothing);
        expect(
          find.byKey(const Key('activity-all-events-page')),
          findsOneWidget,
        );
        tester.view.physicalSize = Size(endWidth, 1050);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('activity-all-events-page')),
          findsOneWidget,
        );
        await tapEventActivity(tester, 'activity-all-events-back');
        expect(
          find.byKey(
            Key(
              endWidth < 800
                  ? 'activity-layout-stacked'
                  : 'activity-layout-wide',
            ),
          ),
          findsOneWidget,
        );
        expect(expanded, findsOneWidget);
        expect(tester.widget<Checkbox>(checkbox).value, isTrue);
        expect(
          wire.requests.where((request) => request.name == activityPollBallot),
          isEmpty,
        );
        await closeEventActivity(tester, wire);
      },
    );
  }

  testWidgets('an idle session close exits history on the next frame', (
    tester,
  ) async {
    // History reads return no past events, so the empty state is on screen.
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [eventOrganization()]
      ..readBody = (request) => request.payload['eventHistory'] is Map
          ? {
              'complete': true,
              'organizations': [eventOrganization(events: const [])],
            }
          : null;
    await mountEventActivity(tester, wire);
    await tapEventActivity(tester, 'activity-calendar');
    await tapEventActivity(tester, 'activity-event-past');
    final allEvents = find.byKey(const Key('activity-all-events-page'));
    expect(allEvents, findsOneWidget);
    expect(wire.reads, hasLength(2));
    expect(find.text('还没有过去的活动'), findsOneWidget);

    final closed = wire.session.close();
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(allEvents, findsNothing);
    expect(find.text('活动暂时不可用'), findsOneWidget);
    // Closing finishes real transport work in the background; the page must not wait for it.
    unawaited(closed);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (code, stageText) in [
    ('activities.readBudgetExceeded', null),
    ('activities.unavailable', '活动暂时不可用'),
    ('bridge.timeout', null),
  ]) {
    testWidgets('history continuation handles $code', (tester) async {
      const next = {'startsAt': '2030-01-04T12:00:00Z', 'eventId': 'past'};
      final past = eventFixture(
        id: 'past',
        title: '已经结束的训练',
        starts: eventNow.subtract(const Duration(days: 1)),
      );
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(events: [past]),
        ]
        ..readBody = (request) => request.payload['eventHistory'] is Map
            ? {
                'complete': true,
                'organizations': [
                  eventOrganization(events: [past], cursor: next),
                ],
              }
            : null;
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-calendar');
      await tapEventActivity(tester, 'activity-event-past');
      expect(find.text('已经结束的训练'), findsOneWidget);
      wire.hold = true;
      await tapEventActivity(tester, 'activity-event-history-next');
      expect(wire.reads.last.payload['eventHistory'], next);
      final row = find.byKey(const Key('activity-all-events-row:past'));
      await reveal(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byKey(const Key('event-stage:past')), findsOneWidget);
      wire.reply(wire.reads.last, const {}, error: code, retryable: true);
      await tester.pumpAndSettle();
      if (code == 'activities.readBudgetExceeded') {
        expect(row, findsOneWidget);
        await closeEventActivity(tester, wire);
        return;
      }
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('已经结束的训练'), findsNothing);
      final allEvents = find.byKey(const Key('activity-all-events-page'));
      if (stageText != null) {
        expect(allEvents, findsNothing);
        expect(find.text(stageText), findsOneWidget);
        expect(
          find.byKey(const Key('activity-event-history-next')),
          findsNothing,
        );
      } else {
        expect(allEvents, findsOneWidget);
        expect(inside(allEvents, find.text('活动暂时不可用')), findsOneWidget);
        expect(inside(allEvents, find.text('重试')), findsOneWidget);
        await tapEventActivity(tester, 'activity-event-history-next');
        expect(wire.reads.last.payload['eventHistory'], isEmpty);
        expect(find.text('已经结束的训练'), findsNothing);
        wire.finish(wire.reads.last);
        await tester.pumpAndSettle();
        expect(find.text('已经结束的训练'), findsOneWidget);
      }
      await closeEventActivity(tester, wire);
    });
  }

  testWidgets('cancelled past rows are faded with a struck-through day', (
    tester,
  ) async {
    final cancelled = eventNow.subtract(const Duration(days: 3, hours: 2));
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [eventOrganization()];
    wire.readBody = (request) => request.payload.containsKey('eventHistory')
        ? {
            'complete': true,
            'organizations': [
              eventOrganization(
                events: [
                  {
                    ...eventFixture(
                      id: 'cancelled',
                      starts: eventNow.subtract(const Duration(days: 3)),
                    ),
                    'status': 'CANCELLED',
                    'cancelledByDisplayName': '曙光',
                    'cancelledAt': cancelled.toIso8601String(),
                  },
                ],
              ),
            ],
          }
        : null;
    await mountEventActivity(tester, wire);
    await tapEventActivity(tester, 'activity-calendar');
    await tapEventActivity(tester, 'activity-event-past');
    final row = find.byKey(const ValueKey('activity-all-events-row:cancelled'));
    final opacity = tester.widget<Opacity>(
      inside(row, find.byType(Opacity)).first,
    );
    expect(opacity.opacity, .55);
    final strike = inside(
      row,
      find.byKey(const Key('activity-event-day-strike')),
    );
    expect(strike, findsOneWidget);
    expect(tester.getSize(strike).width, greaterThan(0));
    expect(inside(row, find.textContaining('已取消 · 曙光')), findsOneWidget);
    await closeEventActivity(tester, wire);
  });

  for (final gate in [
    null,
    'activities.unavailable',
    'activities.upgradeRequired',
  ]) {
    testWidgets('all schedules exits after gate change: $gate', (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [eventOrganization()];
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-calendar');
      final allEvents = find.byKey(const Key('activity-all-events-page'));
      expect(allEvents, findsOneWidget);
      if (gate == null) {
        wire.session.acceptHostCapabilities(
          wire.session.hostCapabilities.where(
            (name) => name != activityEventsCapability,
          ),
        );
        await tester.pump();
      } else {
        wire.readError = gate;
        wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
        await tester.pumpAndSettle();
      }
      expect(allEvents, findsNothing);
      expect(
        find.byKey(const Key('organization-activity-page')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('activity-event-past')), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      await closeEventActivity(tester, wire);
    });
  }

  testWidgets('a limited main read keeps the open schedule list', (
    tester,
  ) async {
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [eventOrganization()]
      ..retryAfterSeconds = 4;
    await mountEventActivity(tester, wire);
    await tapEventActivity(tester, 'activity-calendar');
    final allEvents = find.byKey(const Key('activity-all-events-page'));
    expect(allEvents, findsOneWidget);
    wire.readError = 'activities.readBudgetExceeded';
    wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
    // The first pump delivers the read error; the next paints its feedback.
    await tester.pump();
    await tester.pump();
    expect(allEvents, findsOneWidget);
    expect(find.text('刚刚读过，4 秒后自动刷新'), findsOneWidget);
    await closeEventActivity(tester, wire);
  });

  testWidgets('an old history page cannot return after reconnecting', (
    tester,
  ) async {
    final wire = ActivityWire(eventCapability: true)
      ..connectionGeneration = 1
      ..organizations = [eventOrganization()]
      ..readBody = (request) => request.payload['eventHistory'] is Map
          ? {
              'complete': true,
              'organizations': [eventOrganization(events: [])],
            }
          : null;
    await mountEventActivity(tester, wire);
    await tapEventActivity(tester, 'activity-calendar');
    wire.hold = true;
    await tapEventActivity(tester, 'activity-event-past');
    final oldRead = wire.reads.last;
    expect(oldRead.payload['eventHistory'], isEmpty);

    wire.hold = false;
    wire.connectionGeneration = 2;
    wire.event(activityConnectionEvent);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-all-events-page')), findsNothing);

    await tapEventActivity(tester, 'activity-calendar');
    wire.hold = true;
    await tapEventActivity(tester, 'activity-event-past');
    final newRead = wire.reads.last;
    expect(newRead.payload['eventHistory'], isEmpty);
    expect(newRead.payload['scopeRef'], isNot(oldRead.payload['scopeRef']));
    wire.reply(oldRead, {
      'complete': true,
      'organizations': [
        eventOrganization(
          events: [
            eventFixture(
              id: 'old-page',
              title: '旧连接的活动',
              starts: eventNow.subtract(const Duration(days: 1)),
            ),
          ],
        ),
      ],
    }, activityGeneration: 1);
    await tester.pump();
    expect(find.text('旧连接的活动'), findsNothing);
    wire.finish(newRead);
    await tester.pumpAndSettle();
    expect(find.text('还没有过去的活动'), findsOneWidget);
    expect(find.text('旧连接的活动'), findsNothing);
    await closeEventActivity(tester, wire);
  });

  testWidgets(
    'a continuation response closes history before the connection event',
    (tester) async {
      final cursor = {
        'startsAt': eventNow.toIso8601String(),
        'eventId': 'past',
      };
      final wire = ActivityWire(eventCapability: true)
        ..connectionGeneration = 1
        ..organizations = [eventOrganization()]
        ..readBody = (request) => request.payload['eventHistory'] is Map
            ? {
                'complete': true,
                'organizations': [
                  eventOrganization(
                    events: [
                      eventFixture(
                        id: 'past',
                        title: '上一代的场次',
                        starts: eventNow.subtract(const Duration(days: 1)),
                      ),
                    ],
                    cursor: cursor,
                  ),
                ],
              }
            : null;
      await mountEventActivity(tester, wire);
      await tapEventActivity(tester, 'activity-calendar');
      await tapEventActivity(tester, 'activity-event-past');
      expect(find.text('上一代的场次'), findsOneWidget);
      wire.hold = true;
      await tapEventActivity(tester, 'activity-event-history-next');
      final continuation = wire.reads.last;
      expect(continuation.payload['eventHistory'], cursor);
      wire.connectionGeneration = 2;
      wire.finish(continuation);
      // An incoming bridge message is delivered asynchronously. Schedule this
      // frame before pumping so it must remove the old page on that frame.
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(find.byKey(const Key('activity-all-events-page')), findsNothing);
      expect(find.text('上一代的场次'), findsNothing);
      expect(find.text('还在读取…'), findsNothing);

      final registrations = wire.registrations.length;
      wire.event(activityConnectionEvent);
      await tester.pumpAndSettle();
      expect(wire.registrations, hasLength(registrations));
      expect(find.byKey(const Key('activity-all-events-page')), findsNothing);
      await closeEventActivity(tester, wire);
    },
  );
}

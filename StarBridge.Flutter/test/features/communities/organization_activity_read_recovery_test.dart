import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_event_history.dart';
import 'package:starbridge_flutter/features/common/organization_event_roster.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_history.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/activity_scope_handoff.dart'
    show ActivityScopeHandoff;

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const _target = (type: 'COMMUNITY', id: 'Example');

void main() {
  for (final code in [
    'ACTIVITY_OPERATION_CONFLICT',
    'ACTIVITY_EVENT_REVISION_CONFLICT',
    'ACTIVITY_SIGNUP_REVISION_CONFLICT',
    'ACTIVITY_POLL_CLOSED',
    'ACTIVITY_POLL_REVISION_CONFLICT',
    'ACTIVITY_BALLOT_REVISION_CONFLICT',
    'ACTIVITY_EVENT_FULL',
    'ACTIVITY_SIGNUP_CLOSED',
    'ACTIVITY_EVENT_CLOSED',
    'ACTIVITY_POLL_ALREADY_CONVERTED',
  ]) {
    test(
      'write rejection queues a fresh read behind the old read: $code',
      () async {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [eventOrganization()];
        final reader = OrganizationActivityReader(wire.session, _target)
          ..setActive(true);
        final actions = PollActions(reader);
        addTearDown(() async {
          actions.dispose();
          reader.dispose();
          await wire.session.close();
        });
        await pumpEventQueue();
        wire.hold = true;
        final old = reader.refresh();
        await pumpEventQueue();
        final oldRequest = wire.reads.last;
        wire.other = (request) => wire.reply(request, const {}, error: code);
        var settled = false;
        final write = actions
            .submit(
              code.contains('POLL') || code.contains('BALLOT')
                  ? activityPollBallot
                  : activityEventSignup,
              const {},
            )
            .then((value) {
              settled = true;
              return value;
            });
        await pumpEventQueue();
        expect(wire.reads, hasLength(2));
        expect(settled, isFalse);
        wire.finish(oldRequest);
        await old;
        await pumpEventQueue();
        expect(wire.reads, hasLength(3));
        expect(wire.reads.last.correlationId, isNot(oldRequest.correlationId));
        expect(settled, isFalse);
        wire.organizations = [
          eventOrganization(events: [eventFixture(going: 12)]),
        ];
        wire.finish(wire.reads.last);
        expect(await write, isFalse);
        expect(reader.events.single.going, 12);
        expect(
          actions.error,
          code.contains('CONFLICT') || code == 'ACTIVITY_POLL_CLOSED'
              ? 'conflict'
              : code,
        );
      },
    );
  }

  for (final (kind, firstPage) in [
    ('eventHistory', true),
    ('eventHistory', false),
    ('pollHistory', false),
    ('eventGoingPage', false),
  ]) {
    testWidgets(
      '$kind retries the limited cursor without a main read: first=$firstPage',
      (tester) async {
        size(tester, const Size(1440, 1050));
        final cursor = kind == 'eventHistory'
            ? <String, Object?>{
                'startsAt': eventNow.toIso8601String(),
                'eventId': 'older',
              }
            : <String, Object?>{
                'closesAt': eventNow.toIso8601String(),
                'pollId': pollId,
              };
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [
            {
              ...eventOrganization(
                events: [eventFixture(nextGoing: 'after-member')],
              ),
              'nextPollHistory': cursor,
            },
          ];
        final reader = OrganizationActivityReader(wire.session, _target)
          ..setActive(true);
        final actions = PollActions(reader);
        addTearDown(() async {
          actions.dispose();
          reader.dispose();
          await wire.session.close();
        });
        await tester.pump();
        await tester.pump();
        Widget page() => switch (kind) {
          'eventHistory' => OrganizationEventHistory(
            reader: reader,
            actions: actions,
            stamp: reader.stamp!,
            onInvalidated: () {},
            initialMonth: true,
          ),
          'pollHistory' => OrganizationPollHistory(reader: reader),
          _ => EventRosterDialog(event: reader.events.single, reader: reader),
        };
        // Schedules load page one before the continuation is limited.
        wire.readBody = (_) => {
          'complete': true,
          'organizations': [eventOrganization(events: [], cursor: cursor)],
        };
        if (firstPage) wire.hold = true;
        await tester.pumpWidget(scopedApp(page(), InteractionSuite.standard));
        await tester.pump();
        await tester.pump();
        wire.hold = true;
        if (!firstPage && kind == 'eventHistory') {
          await tester.tap(
            find.byKey(const Key('activity-event-history-next')),
          );
        } else if (kind == 'pollHistory') {
          await tester.tap(find.byType(OutlinedButton).first);
        } else if (kind == 'eventGoingPage') {
          await tester.tap(
            find.byWidgetPredicate(
              (widget) =>
                  widget is StarBridgeActionButton &&
                  widget.controlKey == const Key('activity-event-roster-next'),
            ),
          );
        }
        await tester.pump();
        final limited = wire.reads.last;
        final expected = kind == 'eventGoingPage'
            ? {'eventId': eventId, 'afterAccountId': 'after-member'}
            : firstPage
            ? <String, Object?>{}
            : cursor;
        expect(limited.payload[kind], expected);
        wire.reply(limited, {
          'retryAfterSeconds': 4,
        }, error: 'activities.readBudgetExceeded');
        await tester.pump();
        await tester.pump();
        final reads = wire.reads.length;
        await tester.pump(const Duration(seconds: 3));
        expect(wire.reads, hasLength(reads));
        wire.hold = false;
        wire.readBody = (_) => {
          'complete': true,
          'organizations': [
            eventOrganization(
              events: [
                eventFixture(
                  id: kind == 'eventGoingPage' ? eventId : 'retried',
                  title: '重试的历史活动',
                  starts: eventNow.subtract(const Duration(days: 2)),
                ),
              ],
              polls: [
                {...pollFixture(closed: true), 'title': '重试的历史投票'},
              ],
            ),
          ],
        };
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(wire.reads, hasLength(reads + 1));
        expect(wire.reads.last.payload[kind], expected);
        expect(reader.retryAfterSeconds, isNull);
        expect(reader.readError, isNull);
        if (kind == 'pollHistory') expect(find.text('重试的历史投票'), findsOneWidget);
        if (kind == 'eventHistory') {
          await tester.tap(find.byKey(const Key('activity-event-past')));
          await tester.pump();
          expect(find.text('重试的历史活动'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final exit in [
    'closed',
    'upcoming',
    'account',
    'scope',
    'target',
    'inactive',
    'disposed',
  ]) {
    testWidgets('a limited history does not retry after $exit', (tester) async {
      size(tester, const Size(1440, 1050));
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [eventOrganization()];
      final reader = OrganizationActivityReader(wire.session, _target)
        ..setActive(true);
      final actions = PollActions(reader);
      var disposed = false;
      OrganizationActivityReader? replacement;
      addTearDown(() async {
        actions.dispose();
        if (!disposed) reader.dispose();
        replacement?.dispose();
        await wire.session.close();
      });
      await tester.pump();
      await tester.pump();
      wire.hold = true;
      await tester.pumpWidget(
        scopedApp(
          OrganizationEventHistory(
            reader: reader,
            actions: actions,
            stamp: reader.stamp!,
            onInvalidated: () {},
            initialMonth: true,
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pump();
      final limited = wire.reads.last;
      expect(limited.payload['eventHistory'], isEmpty);
      wire.reply(limited, {
        'retryAfterSeconds': 4,
      }, error: 'activities.readBudgetExceeded');
      // Reads started by leaving must answer, or their timeout timers stay pending.
      wire.hold = false;
      await tester.pump();
      await tester.pump();
      switch (exit) {
        case 'closed':
          await tester.pumpWidget(const SizedBox());
        case 'upcoming':
          await tester.tap(find.byKey(const Key('activity-event-upcoming')));
        case 'account':
          wire.event('account.changed', generation: 2);
        case 'scope':
          ActivityScopeHandoff.of(wire.session).menuOwnsScope.value = true;
        case 'target':
          replacement = OrganizationActivityReader(wire.session, (
            type: 'COMMUNITY',
            id: 'Other',
          ))..setActive(true);
        case 'inactive':
          reader.setActive(false);
        case 'disposed':
          await tester.pumpWidget(const SizedBox());
          reader.dispose();
          disposed = true;
      }
      await tester.pump();
      final reads = wire.reads.length;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(wire.reads, hasLength(reads));
      await tester.pumpWidget(const SizedBox());
    });
  }
}

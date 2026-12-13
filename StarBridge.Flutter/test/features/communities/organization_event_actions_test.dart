import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_event.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';

void main() {
  test('signup keeps its operation id until a read and manual retry', () async {
    final wire = ActivityWire(eventCapability: true)
      ..organizations = [eventOrganization()];
    final reader = OrganizationActivityReader(wire.session, (
      type: 'COMMUNITY',
      id: 'Example',
    ))..setActive(true);
    final actions = PollActions(reader);
    addTearDown(() async {
      actions.dispose();
      reader.dispose();
      await wire.session.close();
    });
    await pumpEventQueue();
    var attempts = 0;
    wire.other = (request) {
      if (request.name != activityEventSignup) return;
      attempts++;
      if (attempts == 1) {
        wire.reply(request, const {}, error: 'ACTIVITY_WRITE_RESULT_UNKNOWN');
        return;
      }
      wire.organizations = [
        eventOrganization(events: [eventFixture(going: 9, response: 'GOING')]),
      ];
      wire.reply(request, {
        'eventId': eventId,
        'status': 'SCHEDULED',
        'eventRevision': 1,
        'signupRevision': 4,
        'operationId': request.payload['operationId'],
      });
    };
    final command = reader.events.single.signup(EventResponse.going);
    expect(await actions.submit(activityEventSignup, command), isFalse);
    expect(actions.uncertain, isTrue);
    expect(actions.canRetry, isFalse);
    expect(await actions.retry(), isFalse);
    await actions.refresh();
    expect(actions.canRetry, isTrue);
    expect(attempts, 1);
    expect(await actions.retry(), isTrue);
    final requests = wire.requests
        .where((request) => request.name == activityEventSignup)
        .toList();
    expect(requests, hasLength(2));
    expect(requests.first.payload['operationId'], isA<String>());
    expect(requests.first.payload, requests.last.payload);
    expect(reader.events.single.response, EventResponse.going);
  });

  for (final alreadySaved in [false, true]) {
    test(
      'event reminder reads back before reusing its operation ID: saved=$alreadySaved',
      () async {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [eventOrganization()];
        final reader = OrganizationActivityReader(wire.session, (
          type: 'COMMUNITY',
          id: 'Example',
        ))..setActive(true);
        final actions = PollActions(reader);
        final reminder = actions.reminderFor(eventId);
        addTearDown(() async {
          actions.dispose();
          reader.dispose();
          await wire.session.close();
        });
        await pumpEventQueue();
        var enabled = true;
        final writes = <Map<String, Object?>>[];
        wire.other = (request) {
          if (request.name == activityReminderRead) {
            wire.reply(request, {'enabled': enabled, 'available': true});
          }
          if (request.name != activityReminderSet) return;
          writes.add(request.payload);
          if (writes.length == 1) {
            enabled = !alreadySaved;
            wire.reply(
              request,
              const {},
              error: 'ACTIVITY_WRITE_RESULT_UNKNOWN',
            );
          } else {
            enabled = false;
            wire.reply(request, {'enabled': false, 'available': true});
          }
        };
        await reminder.read();
        await reminder.setEnabled(false);
        expect(reminder.uncertain, isTrue);
        await reminder.setEnabled(false);
        await reminder.retry();
        expect(writes, hasLength(1));
        expect(writes.single['operationId'], isA<String>());
        await reminder.read();
        expect(reminder.canRetry, !alreadySaved);
        expect(reminder.uncertain, !alreadySaved);
        expect(writes, hasLength(1));
        await reminder.retry();
        expect(writes, hasLength(alreadySaved ? 1 : 2));
        expect(writes.first, writes.last);
        expect(reminder.enabled, isFalse);
        expect(reminder.uncertain, isFalse);
      },
    );
  }
}

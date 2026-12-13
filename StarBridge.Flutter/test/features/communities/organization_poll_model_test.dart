import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';

void main() {
  test(
    'tie, zero and settled results keep counts and safe name projections',
    () {
      expect(samplePoll(tie: true).leaders, hasLength(2));
      expect(samplePoll(zero: true).leaders, isEmpty);
      final poll = samplePoll(closed: true, names: true);
      expect(poll.closed(DateTime.now()), isTrue);
      expect(poll.options.first.names, contains('白帆'));
      expect(pollDisplayName(null), '成员');
    },
  );

  test('time options use local time and preserve fixed author zone', () {
    final poll = OrganizationPoll.fromWire(pollFixture(schedule: true));
    final option = poll.options.first;
    expect(
      pollOptionLabel(option),
      contains(pollClock(option.startsAt!.toLocal())),
    );
    expect(pollZoneOffset('+08:00'), const Duration(hours: 8));
    if (option.startsAt!.toLocal().timeZoneOffset != const Duration(hours: 8)) {
      expect(pollAuthorTime(option), contains('20:00–22:00'));
    }
  });

  test('first ballot sends explicit null and a replacement uses the confirmed revision', () {
    final first = samplePoll().ballot({'option-0'});
    expect(first.containsKey('expectedBallotRevision'), isTrue);
    expect(first['expectedBallotRevision'], isNull);
    expect(
      samplePoll(voted: true).ballot({'option-0'})['expectedBallotRevision'],
      1,
    );
  });

  test('old ballot replies cannot lock the new activity scope', () async {
    const target = (type: 'COMMUNITY', id: 'EXAMPLE');
    final wire = ActivityWire()
      ..connectionGeneration = 1
      ..organizations = [
        pollOrganization(target.type, target.id, [pollFixture()]),
      ];
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await Future<void>.delayed(Duration.zero);
    final actions = PollActions(reader);
    late BridgeEnvelope oldWrite, newWrite;
    wire.other = (request) => oldWrite = request;
    final ballot = samplePoll().ballot({'option-0'});
    final old = actions.submit(activityPollBallot, ballot);
    wire.connectionGeneration = 2;
    wire.event(activityConnectionEvent);
    await Future<void>.delayed(Duration.zero);
    expect(wire.registrations.last.payload, isNot(contains('openIntent')));
    expect(actions.busy, isFalse);
    wire.other = (request) => newWrite = request;
    final fresh = actions.submit(activityPollBallot, ballot);
    wire.reply(
      oldWrite,
      {'operationId': 'obsolete-operation'},
      activityGeneration: 1,
      error: 'ACTIVITY_WRITE_RESULT_UNKNOWN',
    );
    expect(await old, isFalse);
    expect(actions.busy, isTrue);
    expect(actions.uncertain, isFalse);
    expect(actions.canRetry, isFalse);
    wire.reply(newWrite, {'receipt': {}});
    expect(await fresh, isTrue);
    expect(actions.busy, isFalse);
    actions.dispose();
    reader.dispose();
    await wire.session.close();
  });

  test('unknown ballot waits for readback and only a manual retry reuses operation ID', () async {
    const target = (type: 'COMMUNITY', id: 'EXAMPLE');
    final wire = ActivityWire()
      ..organizations = [
        pollOrganization(target.type, target.id, [pollFixture()]),
      ];
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await Future<void>.delayed(Duration.zero);
    final actions = PollActions(reader);
    final writes = <Map<String, Object?>>[];
    wire.other = (request) {
      writes.add(request.payload);
      wire.reply(request, {
        'operationId': 'fixture-operation',
      }, error: 'ACTIVITY_WRITE_RESULT_UNKNOWN');
    };
    await actions.submit(activityPollBallot, samplePoll().ballot({'option-0'}));
    expect(actions.canRetry, isFalse);
    expect(writes, hasLength(1));
    final own = wire.organizations;
    wire.organizations = [
      pollOrganization(target.type, 'OTHER', [pollFixture()]),
    ];
    await actions.refresh();
    expect(actions.canRetry, isFalse);
    wire.organizations = own;
    await actions.refresh();
    expect(actions.canRetry, isTrue);
    expect(writes, hasLength(1));
    await actions.retry();
    expect(writes.last['operationId'], 'fixture-operation');
    expect(writes.last['command'], writes.first['command']);
    actions.dispose();
    reader.dispose();
    await wire.session.close();
  });
}

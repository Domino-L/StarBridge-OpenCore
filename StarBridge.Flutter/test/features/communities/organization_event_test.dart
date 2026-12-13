import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_event.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';

import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';

void main() {
  test('event phase includes the thirty minute boundary and stops after two hours without duration', () {
    final start = eventNow.add(const Duration(minutes: 30));
    final event = OrganizationEvent.fromWire(
      eventFixture(starts: start, duration: null),
    );
    expect(
      event.phase(eventNow.subtract(const Duration(seconds: 1))),
      EventPhase.upcoming,
    );
    expect(event.phase(eventNow), EventPhase.soon);
    expect(
      event.progress(eventNow.add(const Duration(minutes: 18))),
      closeTo(.6, .0001),
    );
    expect(event.phase(start), EventPhase.running);
    expect(event.phase(start.add(const Duration(hours: 2))), EventPhase.past);
  });

  test(
    'an early signup cutoff freezes responses while the event is upcoming',
    () {
      final event = OrganizationEvent.fromWire(eventFixture(closes: eventNow));
      expect(event.phase(eventNow), EventPhase.upcoming);
      expect(
        event.signupOpen(eventNow.subtract(const Duration(milliseconds: 1))),
        isTrue,
      );
      expect(event.signupOpen(eventNow), isFalse);
    },
  );

  test('a full event still accepts a decline from its registered viewer', () {
    final event = OrganizationEvent.fromWire(
      eventFixture(going: 12, response: 'GOING'),
    );
    expect(event.full, isTrue);
    expect(event.signupOpen(eventNow), isTrue);
    expect(event.signup(EventResponse.declined), {
      'eventId': eventId,
      'response': 'DECLINED',
      'expectedSignupRevision': 4,
    });
    expect(event.roster.first, '你');
  });

  test('a cancelled event stays upcoming until its original start', () {
    final event = OrganizationEvent.fromWire(eventFixture(cancelled: true));
    expect(event.phase(eventNow), EventPhase.cancelled);
    expect(event.phase(event.started), EventPhase.past);
    expect(event.signupOpen(eventNow), isFalse);
  });

  test(
    'only tied leading eligible time slots convert, with no voter projection',
    () {
      final raw = pollFixture(count: 4, closesAt: eventNow, tie: true);
      final options = raw['options'] as List<Map<String, Object?>>;
      for (final (index, option) in options.indexed) {
        option['startsAt'] = eventNow
            .add(Duration(days: index + 1))
            .toIso8601String();
        option['endsAt'] = eventNow
            .add(Duration(days: index + 1, hours: 2))
            .toIso8601String();
        option['voteCount'] = index == 0 || index == 2 ? 4 : 1;
      }
      expect(
        convertibleEventSlots(OrganizationPoll.fromWire(raw), eventNow),
        isEmpty,
      );
      final poll = OrganizationPoll.fromWire({
        ...raw,
        'kind': 'SCHEDULE',
        'status': 'ENDED',
      });
      expect(convertibleEventSlots(poll, eventNow).map((slot) => slot.id), [
        'option-0',
        'option-2',
      ]);
    },
  );
}

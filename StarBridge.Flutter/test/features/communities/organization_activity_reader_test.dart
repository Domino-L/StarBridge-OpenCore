import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/activity_scope_handoff.dart'
    show ActivityScopeHandoff;
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';

const target = (type: 'COMMUNITY', id: 'EXAMPLE');
Future<void> flush() => Future<void>.delayed(Duration.zero);

/// Main reads from a relay that serves schedules list the events feature.
ActivityWire scheduleWire({bool capability = true, bool feature = true}) {
  final wire = ActivityWire(eventCapability: capability);
  return wire
    ..readBody = (_) => {
      'complete': wire.complete,
      'organizations': wire.organizations,
      if (feature) 'features': ['events'],
    };
}

void main() {
  test('a retained tab reuses its read and scope for five minutes', () async {
    var now = DateTime.utc(2030);
    final wire = ActivityWire()..hold = true;
    final reader = OrganizationActivityReader(
      wire.session,
      target,
      now: () => now,
    )..setActive(true);
    addTearDown(() async {
      reader.dispose();
      await wire.session.close();
    });
    await pumpEventQueue();
    final first = reader.refresh(), second = reader.refresh();
    expect(wire.reads, hasLength(1));
    reader.setActive(false);
    wire.hold = false;
    wire.finish(wire.reads.single);
    await Future.wait([first, second]);
    await pumpEventQueue();
    expect(reader.complete, isTrue);

    now = now.add(const Duration(minutes: 4));
    reader.setActive(true);
    await pumpEventQueue();
    expect(wire.reads, hasLength(1));
    expect(wire.closes, isEmpty);

    reader.setActive(false);
    now = now.add(const Duration(minutes: 1));
    reader.setActive(true);
    await pumpEventQueue();
    expect(wire.reads, hasLength(2));
    expect(wire.registrations, hasLength(1));
  });

  test(
    'account change clears an inactive reader before the next visit',
    () async {
      final wire = ActivityWire();
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      addTearDown(() async {
        reader.dispose();
        await wire.session.close();
      });
      await pumpEventQueue();
      expect(reader.complete, isTrue);
      reader.setActive(false);
      wire.event('account.changed', generation: 2);
      await pumpEventQueue();
      expect(reader.complete, isNull);
      wire.hold = true;
      reader.setActive(true);
      await pumpEventQueue();
      expect(wire.reads, hasLength(2));
      expect(wire.reads.last.sessionGeneration, 2);
      expect(reader.complete, isNull);
    },
  );

  test('the menu retires the main scope and keeps its projection', () async {
    final wire = ActivityWire();
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    addTearDown(() async {
      reader.dispose();
      await wire.session.close();
    });
    await pumpEventQueue();
    final first = wire.scope;
    final menu = ActivityScopeHandoff.of(wire.session).menuOwnsScope;
    menu.value = true;
    await pumpEventQueue();
    expect(reader.complete, isTrue);
    expect(reader.stamp, isNull);
    expect(wire.closes.single.payload['scopeRef'], first);
    menu.value = false;
    await pumpEventQueue();
    expect(wire.reads, hasLength(2));
    expect(reader.stamp?.reference, isNot(first));
  });

  test(
    'schedules need both the host capability and the read feature',
    () async {
      const organization = (type: 'COMMUNITY', id: 'Example');
      for (final (capability, feature) in [
        (true, false),
        (false, true),
        (true, true),
      ]) {
        final wire = scheduleWire(capability: capability, feature: feature)
          ..organizations = [eventOrganization()];
        final reader = OrganizationActivityReader(wire.session, organization)
          ..setActive(true);
        await pumpEventQueue();
        expect(reader.status, OrganizationActivityStatus.ready);
        expect(reader.eventsVisible, capability && feature);
        expect(reader.events, hasLength(capability && feature ? 1 : 0));
        reader.dispose();
        await wire.session.close();
      }
    },
  );

  test(
    'the official main fleet zone reaches the reader like a community zone',
    () async {
      const fleet = (type: 'OFFICIAL_FLEET', id: '7');
      final wire = scheduleWire()
        ..organizations = [
          {
            ...eventOrganization(),
            'scopeType': fleet.type,
            'scopeId': fleet.id,
          },
        ];
      final reader = OrganizationActivityReader(wire.session, fleet)
        ..setActive(true);
      addTearDown(() async {
        reader.dispose();
        await wire.session.close();
      });
      await pumpEventQueue();
      expect(reader.eventsVisible, isTrue);
      expect(reader.organizationTimeZone, 'Asia/Shanghai');
      expect(reader.organizationTimeZoneOffsetMinutes, 480);
    },
  );

  test(
    'a failed read clears the schedule feature until a read lists it again',
    () async {
      const organization = (type: 'COMMUNITY', id: 'Example');
      final wire = scheduleWire()..organizations = [eventOrganization()];
      final protocol = ActivityProtocol.of(wire.session);
      final reader = OrganizationActivityReader(wire.session, organization)
        ..setActive(true);
      addTearDown(() async {
        reader.dispose();
        await wire.session.close();
      });
      await pumpEventQueue();
      expect(protocol.eventsVisible, isTrue);
      wire.readError = 'bridge.timeout';
      await reader.refresh();
      expect(reader.status, OrganizationActivityStatus.unavailable);
      expect(protocol.eventsVisible, isFalse);
      expect(reader.events, isEmpty);
      final reads = wire.reads.length;
      await pumpEventQueue();
      expect(wire.reads, hasLength(reads), reason: 'no reread loop');
      wire.readError = null;
      await reader.refresh();
      expect(protocol.eventsVisible, isTrue);
      expect(reader.events.single.id, eventId);
      wire.readBody = (_) => {
        'complete': wire.complete,
        'organizations': wire.organizations,
      };
      await reader.refresh();
      expect(protocol.eventsVisible, isFalse, reason: 'features dropped');
      expect(reader.events, isEmpty);
    },
  );

  test(
    'event openIntent focuses an event and reconnection rereads without intent',
    () async {
      const organization = (type: 'COMMUNITY', id: 'Example');
      final wire = scheduleWire()
        ..connectionGeneration = 1
        ..organizations = [eventOrganization()];
      final gate = ActivityProtocol.of(wire.session);
      // A schedule notice is only shown after a main read listed the feature.
      gate.observeEventsFeature(true);
      final opening = gate.opening(
        organization,
        event: eventId,
        current: () => true,
      )!;
      final reader = OrganizationActivityReader(wire.session, organization)
        ..setActive(true, opening: opening);
      addTearDown(() async {
        reader.dispose();
        await wire.session.close();
      });
      await pumpEventQueue();
      expect(reader.focusedEvent, eventId);
      expect(wire.registrations.single.payload['openIntent'], isTrue);
      expect(wire.reads.single.payload['eventId'], eventId);
      expect(reader.events.single.id, eventId);
      wire.connectionGeneration = 2;
      wire.event(activityConnectionEvent);
      await pumpEventQueue();
      expect(wire.registrations.last.payload, isNot(contains('openIntent')));
      expect(reader.stamp?.connection, 2);
      expect(reader.events.single.id, eventId);
      wire.session.acceptHostCapabilities(
        wire.session.hostCapabilities.where(
          (name) => name != activityEventsCapability,
        ),
      );
      await pumpEventQueue();
      expect(reader.events, isEmpty);
      expect(reader.focusedEvent, isNull);
    },
  );

  test('past schedules and going names send separate scoped cursors', () async {
    final wire = scheduleWire()
      ..organizations = [
        eventOrganization(
          cursor: {'eventId': eventId, 'startsAt': eventNow.toIso8601String()},
          events: [eventFixture(nextGoing: 'opaque-next')],
        ),
      ];
    final reader = OrganizationActivityReader(wire.session, (
      type: 'COMMUNITY',
      id: 'Example',
    ))..setActive(true);
    addTearDown(() async {
      reader.dispose();
      await wire.session.close();
    });
    await pumpEventQueue();
    final past = await reader.eventHistory();
    expect(wire.reads.last.payload['eventHistory'], isEmpty);
    await reader.eventHistory(past.cursor);
    expect(wire.reads.last.payload['eventHistory'], past.cursor);
    final page = await reader.eventGoingPage(eventId, 'opaque-next');
    expect(page?.id, eventId);
    expect(wire.reads.last.payload['eventGoingPage'], {
      'eventId': eventId,
      'afterAccountId': 'opaque-next',
    });
  });

  test('session rejects a late previous-connection reply without scope cancellation', () async {
    final wire = ActivityWire()..hold = true;
    wire.event(activityConnectionEvent, activityGeneration: 2);
    await flush();
    final response = wire.session.request(
      activityReadMethod,
      accountContext: ActivityWire.account(1),
      payload: const {'schemaVersion': 1},
    );
    final rejected = expectLater(
      response,
      throwsA(
        predicate<Object>(
          (error) => activityError(error) == 'activities.staleScope',
        ),
      ),
    );
    await flush();
    wire.reply(wire.reads.single, const {
      'complete': true,
      'organizations': [],
    }, activityGeneration: 1);
    await rejected;
    await wire.session.close();
  });

  test(
    'unsupported, retired and handed-off openings cannot reach later readers',
    () async {
      final wire = ActivityWire()..connectionGeneration = 1;
      final session = wire.session, gate = ActivityProtocol.of(wire.session);
      final capabilities = session.hostCapabilities.toList();
      session.acceptHostCapabilities(['account.getCurrent']);
      expect(gate.opening(target, current: () => true), isNull);
      final reader = OrganizationActivityReader(session, target)
        ..setActive(true);
      await flush();
      expect(wire.registrations, isEmpty);
      session.acceptHostCapabilities(capabilities);
      await flush();
      expect(wire.registrations.single.payload, isNot(contains('openIntent')));
      var ownsNavigation = true;
      final detached = gate.opening(target, current: () => ownsNavigation)!;
      ownsNavigation = false;
      reader.open(detached);
      await flush();
      expect(wire.registrations, hasLength(1));

      final previousWindow = gate.opening(target, current: () => true)!;
      final handoff = ActivityScopeHandoff.of(session);
      handoff.menuOwnsScope.value = true;
      handoff.menuOwnsScope.value = false;
      reader.open(previousWindow);
      await flush();
      expect(wire.registrations, hasLength(2));
      expect(wire.probes, 0);

      final previousConnection = gate.opening(target, current: () => true)!;
      wire.connectionGeneration = 2;
      wire.event(activityConnectionEvent);
      await flush();
      reader.open(previousConnection);
      expect(wire.registrations, hasLength(3));
      expect(wire.registrations.last.payload, isNot(contains('openIntent')));
      reader.dispose();
      await session.close();
    },
  );

  test('read budget failures do not reread on an invalidation', () async {
    final wire = ActivityWire()..readError = 'activities.readBudgetExceeded';
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await flush();
    expect(reader.readError, 'activities.readBudgetExceeded');
    // The host's deadline owns retry timing even if invalidations arrive.
    expect(reader.automaticRetry, isTrue);
    wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
    await flush();
    expect(wire.reads, hasLength(1));
    reader.dispose();
    await wire.session.close();
  });

  test('only an explicit opening probes a confirmed closure once', () async {
    final wire = ActivityWire()..blocked = 'activities.unavailable';
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await flush();
    expect(reader.status, OrganizationActivityStatus.unavailable);
    final blockedReads = (wire.registrations.length, wire.reads.length);
    await reader.refresh();
    expect((wire.registrations.length, wire.reads.length), blockedReads);
    expect(wire.probes, 0);
    reader.open(
      ActivityProtocol.of(wire.session).opening(target, current: () => true)!,
    );
    await flush();
    expect(wire.probes, 1);
    expect(reader.status, OrganizationActivityStatus.ready);
    final handoff = ActivityScopeHandoff.of(wire.session);
    handoff.menuOwnsScope.value = true;
    handoff.menuOwnsScope.value = false;
    await flush();
    expect(wire.registrations.last.payload, isNot(contains('openIntent')));
    reader.setActive(false);
    reader.setActive(true);
    await flush();
    expect(wire.registrations.last.payload, isNot(contains('openIntent')));
    reader.dispose();
    await wire.session.close();
  });

  test('connection change rereads without open intent and drops a late reply and event', () async {
    final wire = ActivityWire()..connectionGeneration = 1;
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await flush();
    wire.hold = true;
    final old = reader.request(activityReadMethod);
    final rejected = expectLater(old, throwsA(isA<Exception>()));
    await flush();
    final request = wire.reads.last;
    wire.connectionGeneration = 2;
    wire.hold = false;
    wire.event(activityConnectionEvent);
    await flush();
    wire.reply(request, const {
      'complete': true,
      'organizations': [],
    }, activityGeneration: 1);
    await rejected;
    final reads = wire.reads.length;
    wire.event(
      activityInvalidatedEvent,
      scopeRef: wire.scope,
      activityGeneration: 1,
    );
    wire.event(activityConnectionEvent, activityGeneration: 1);
    await flush();
    expect(wire.reads, hasLength(reads));
    expect(wire.registrations.last.payload, isNot(contains('openIntent')));
    expect(reader.status, OrganizationActivityStatus.ready);
    reader.dispose();
    await wire.session.close();
  });

  test(
    'a failed refresh clears the previous organization projection',
    () async {
      final wire = ActivityWire()
        ..organizations = [
          {
            'scopeType': target.type,
            'scopeId': target.id,
            'viewerCapabilities': {
              'canCreatePoll': true,
              'canCreateEvent': true,
            },
          },
        ];
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      await flush();
      expect(reader.canCreatePoll, isTrue);
      expect(reader.canCreateEvent, isTrue);
      expect(reader.complete, isTrue);
      wire.readError = 'activities.unavailable';
      await reader.refresh();
      expect(reader.status, OrganizationActivityStatus.unavailable);
      expect(reader.complete, isNull);
      expect(reader.canCreatePoll, isFalse);
      expect(reader.canCreateEvent, isFalse);
      reader.dispose();
      await wire.session.close();
    },
  );

  test('two stale scopes stop auto retry and allow a manual retry', () async {
    final wire = ActivityWire()..readError = 'activities.staleScope';
    final reader = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await flush();
    expect(wire.reads, hasLength(2));
    expect(wire.registrations, hasLength(2));
    expect(reader.status, OrganizationActivityStatus.unavailable);
    expect(reader.automaticRetry, isFalse);
    expect(reader.complete, isNull);
    wire.readError = null;
    await reader.refresh();
    expect(wire.reads, hasLength(3));
    expect(reader.status, OrganizationActivityStatus.ready);
    reader.dispose();
    await wire.session.close();
  });

  test(
    'incomplete response preserves complete and selects both scope keys',
    () async {
      final wire = ActivityWire()
        ..complete = false
        ..organizations = [
          {
            'scopeType': 'OFFICIAL_FLEET',
            'scopeId': 'EXAMPLE',
            'viewerCapabilities': {
              'canCreatePoll': false,
              'canCreateEvent': true,
            },
          },
          {
            'scopeType': 'COMMUNITY',
            'scopeId': 'EXAMPLE',
            'viewerCapabilities': {
              'canCreatePoll': true,
              'canCreateEvent': false,
            },
          },
        ];
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      await flush();
      expect(reader.status, OrganizationActivityStatus.ready);
      expect(reader.complete, isFalse);
      expect(reader.canCreatePoll, isTrue);
      expect(reader.canCreateEvent, isFalse);
      reader.dispose();
      await wire.session.close();
    },
  );

  test(
    'wrong generation or scope and other event types do not reread',
    () async {
      final wire = ActivityWire();
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      await flush();
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope, generation: 0);
      wire.event(activityInvalidatedEvent, scopeRef: 'some-other-scope');
      wire.event('activities.changed', scopeRef: wire.scope);
      await flush();
      expect(wire.reads, hasLength(1));
      wire.hold = true;
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await flush();
      expect(wire.reads, hasLength(2));
      for (var i = 0; i < 4; i++) {
        wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      }
      await flush();
      expect(wire.reads, hasLength(2));
      wire.hold = false;
      wire.finish(wire.reads.last);
      await flush();
      expect(wire.reads, hasLength(3));
      reader.dispose();
      await wire.session.close();
    },
  );

  test('scope changes and closed pages ignore delayed reads', () async {
    final wire = ActivityWire()..hold = true;
    final old = OrganizationActivityReader(wire.session, target)
      ..setActive(true);
    await flush();
    final first = wire.reads.single;
    old.dispose();
    final next = OrganizationActivityReader(wire.session, (
      type: 'COMMUNITY',
      id: 'OTHER',
    ))..setActive(true);
    await flush();
    expect(wire.closes.single.payload['scopeRef'], first.payload['scopeRef']);
    wire.finish(first);
    await flush();
    expect(next.complete, isNull);
    wire.finish(wire.reads.last);
    await flush();
    expect(next.status, OrganizationActivityStatus.ready);
    next.dispose();
    await wire.session.close();
  });

  test(
    'a hidden mounted reader rejects a reply after another reader takes scope',
    () async {
      final wire = ActivityWire()..hold = true;
      final old = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      OrganizationActivityReader? next;
      addTearDown(() async {
        old.dispose();
        next?.dispose();
        await wire.session.close();
      });
      await flush();
      final delayed = wire.reads.single;
      old.setActive(false);
      next = OrganizationActivityReader(wire.session, (
        type: 'COMMUNITY',
        id: 'OTHER',
      ))..setActive(true);
      await flush();
      expect(
        old.stamp,
        isNull,
        reason: 'mounted but no longer the scope owner',
      );
      wire.reply(delayed, {
        'complete': true,
        'organizations': [
          {
            'scopeType': target.type,
            'scopeId': target.id,
            'viewerCapabilities': {'canCreatePoll': true},
          },
        ],
      });
      await flush();
      expect(old.complete, isNull);
      expect(old.canCreatePoll, isFalse);
      expect(old.lastRead, isNull);
      expect(next.complete, isNull);
      expect(
        wire.reads,
        hasLength(2),
        reason: 'old reader must not retake the scope',
      );
      wire.finish(wire.reads.last);
      await flush();
      expect(next.status, OrganizationActivityStatus.ready);
      expect(old.complete, isNull);
    },
  );

  test(
    'account generation retires pending data and stale scope retries once',
    () async {
      final wire = ActivityWire()..hold = true;
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      await flush();
      final first = wire.reads.single;
      wire.event('account.changed', generation: 2);
      await flush();
      wire.finish(first);
      await flush();
      expect(reader.complete, isNull);
      final active = wire.reads.last;
      expect(active.sessionGeneration, 2);
      wire.finish(active, error: 'activities.staleScope');
      await flush();
      expect(
        wire.reads.last.payload['scopeRef'],
        isNot(active.payload['scopeRef']),
      );
      wire.finish(wire.reads.last);
      await flush();
      expect(reader.status, OrganizationActivityStatus.ready);
      reader.dispose();
      await wire.session.close();
    },
  );
}

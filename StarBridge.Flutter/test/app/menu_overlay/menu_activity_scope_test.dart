import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';

const desktopTarget = (type: 'OFFICIAL_FLEET', id: '7');
const menuTarget = (type: 'COMMUNITY', id: 'B');

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const primary = MethodChannel('activity/primary');
  const surface = MethodChannel('activity/surface');
  late ActivityWire wire;
  late MenuBridgeRelay relay;
  late MenuPageRelay menu;
  late OrganizationActivityReader desktop;
  int? opening;

  setUp(() async {
    wire = ActivityWire()
      ..connectionGeneration = 1
      ..organizations = [
        {
          'scopeType': desktopTarget.type,
          'scopeId': desktopTarget.id,
          'viewerCapabilities': {'canCreatePoll': true},
        },
        {
          'scopeType': menuTarget.type,
          'scopeId': menuTarget.id,
          'viewerCapabilities': {'canCreateEvent': true},
        },
      ];
    desktop = OrganizationActivityReader(wire.session, desktopTarget)
      ..setActive(true);
    await pumpEventQueue();
    opening = 1;
    menu = MenuPageRelay(surface)
      ..update(opening: 1, wanted: true, enabled: true);
    relay = MenuBridgeRelay(wire.session, mode: () => null, channel: primary);
    messenger.setMockMethodCallHandler(primary, (call) async {
      if (call.method == 'bridgeEvent') menu.accept(call.arguments);
      return null;
    });
    messenger.setMockMethodCallHandler(
      surface,
      (call) => relay.handle(
        call.arguments,
        opening: opening,
        isCurrent: () => opening != null,
      ),
    );
  });

  tearDown(() async {
    desktop.dispose();
    relay.dispose();
    menu.dispose();
    await wire.session.close();
    messenger.setMockMethodCallHandler(primary, null);
    messenger.setMockMethodCallHandler(surface, null);
  });

  test(
    'menu projects event names and only forwards its own roster cursor',
    () async {
      wire.session.acceptHostCapabilities([
        ...wire.session.hostCapabilities,
        activityEventsCapability,
      ]);
      wire.organizations = [
        {
          ...eventOrganization(
            events: [
              {
                ...eventFixture(nextGoing: 'host-page'),
                'authorAccountId': 'synthetic-author',
                'goingAccountIds': ['synthetic-member'],
              },
            ],
          ),
          'scopeId': menuTarget.id,
        },
      ];
      final session = (await menu.connect())!;
      final overlay = OrganizationActivityReader(session, menuTarget)
        ..setActive(true);
      addTearDown(overlay.dispose);
      await pumpEventQueue();
      expect(overlay.eventsVisible, isTrue);
      final event = overlay.events.single;
      expect(event.goingNames, contains('曙光'));
      expect(event.nextGoingAfter, isNot('host-page'));
      await overlay.eventGoingPage(event.id, event.nextGoingAfter!);
      expect(wire.reads.last.payload['eventGoingPage'], {
        'eventId': event.id,
        'afterAccountId': 'host-page',
      });
      final count = wire.reads.length;
      await expectLater(
        overlay.eventGoingPage(event.id, 'host-page'),
        throwsA(isA<BridgeClientException>()),
      );
      expect(wire.reads, hasLength(count));

      overlay.setActive(false);
      await pumpEventQueue();
      final row = wire.organizations.single;
      wire.organizations = [
        {
          ...row,
          'events': [eventFixture(nextGoing: 'replacement-host-page')],
        },
      ];
      overlay.setActive(true);
      await pumpEventQueue();
      final replacement = overlay.events.single.nextGoingAfter!;
      expect(replacement, isNot(event.nextGoingAfter));
      final beforeReplay = wire.reads.length;
      await expectLater(
        overlay.eventGoingPage(event.id, event.nextGoingAfter!),
        throwsA(isA<BridgeClientException>()),
      );
      expect(wire.reads, hasLength(beforeReplay));
      await overlay.eventGoingPage(event.id, replacement);
      expect(wire.reads.last.payload['eventGoingPage'], {
        'eventId': event.id,
        'afterAccountId': 'replacement-host-page',
      });
    },
  );

  void hide() {
    relay.retire();
    opening = null;
    menu.update(opening: 1, wanted: false, enabled: true);
  }

  for (final closesPage in [false, true]) {
    test(
      'desktop restores after menu ${closesPage ? 'closes activity' : 'hides'}',
      () async {
        final session = (await menu.connect())!;
        final overlay = OrganizationActivityReader(session, menuTarget)
          ..setActive(true);
        addTearDown(overlay.dispose);
        await pumpEventQueue();
        final ref = wire.scope;
        expect(wire.currentTarget, menuTarget);
        expect(overlay.canCreateEvent, isTrue);
        expect(overlay.canCreatePoll, isFalse);
        expect(desktop.canCreatePoll, isTrue);
        expect(desktop.canCreateEvent, isFalse);
        wire.event(activityInvalidatedEvent, scopeRef: ref);
        await pumpEventQueue();
        expect(wire.reads, hasLength(3));
        expect(wire.registrations, hasLength(2));

        final owner = (await session.request(
          'account.getCurrent',
          payload: {'schemaVersion': 1},
        )).accountContext;
        for (final method in [activityReadMethod, activityScopeMethod]) {
          final before = wire.requests.length;
          await expectLater(
            session.request(
              method,
              accountContext: owner,
              payload: {'schemaVersion': 1, 'scopeRef': 'scope-1'},
            ),
            throwsA(
              isA<BridgeClientException>().having(
                (error) => error.code,
                'code',
                'activities.staleScope',
              ),
            ),
          );
          expect(wire.requests, hasLength(before));
        }

        if (closesPage) {
          overlay.setActive(false);
        } else {
          hide();
        }
        await pumpEventQueue();
        expect(
          wire.closes.where((request) => request.payload['scopeRef'] == ref),
          hasLength(1),
        );
        expect(wire.currentTarget, desktopTarget);
        expect(wire.registrations, hasLength(3));
        expect(wire.reads, hasLength(4));
        expect(desktop.canCreatePoll, isTrue);
        expect(desktop.canCreateEvent, isFalse);
      },
    );
  }

  test('menu explicit opening forwards intent and hides a write reply after retirement', () async {
    final session = (await menu.connect())!;
    final opening = ActivityProtocol.of(session)
        .opening(menuTarget, current: () => menu.active);
    final overlay = OrganizationActivityReader(session, menuTarget)
      ..setActive(true, opening: opening);
    addTearDown(overlay.dispose);
    await pumpEventQueue();
    expect(wire.registrations.first.payload, isNot(contains('openIntent')));
    expect(wire.registrations.last.payload, containsPair('openIntent', true));
    BridgeEnvelope? pending;
    wire.other = (request) => pending = request;
    final write = overlay.request(activityPollBallot, {
      'command': {
        'pollId': 'fixture',
        'optionIds': ['a'],
        'expectedBallotRevision': null,
      },
    });
    final rejected = expectLater(write, throwsA(isA<BridgeClientException>()));
    await pumpEventQueue();
    expect(pending?.name, activityPollBallot);
    hide();
    wire.reply(pending!, const {'receipt': {}});
    await rejected;
    await pumpEventQueue();
    expect(wire.registrations.last.payload, isNot(contains('openIntent')));
  });

  test(
    'primary drops the menu open intent if its connection changed in transit',
    () async {
      final session = (await menu.connect())!;
      final opening = ActivityProtocol.of(session)
          .opening(menuTarget, current: () => menu.active);
      wire.connectionGeneration = 2;
      ActivityProtocol.of(wire.session).acceptConnection(2);
      final overlay = OrganizationActivityReader(session, menuTarget)
        ..setActive(true, opening: opening);
      addTearDown(overlay.dispose);
      await pumpEventQueue();
      expect(wire.registrations, hasLength(2));
      expect(
        wire.registrations.map((request) => request.payload['scopeId']),
        [desktopTarget.id, menuTarget.id],
      );
      expect(
        wire.registrations.last.payload,
        containsPair('scopeId', menuTarget.id),
      );
      expect(wire.registrations.last.payload, isNot(contains('openIntent')));
      expect(wire.reads, hasLength(2));
      expect(wire.probes, 0);
    },
  );

  test('hide during registration retires the late reference before restoring desktop', () async {
    final session = (await menu.connect())!;
    wire.holdRegistration = true;
    final overlay = OrganizationActivityReader(session, menuTarget)
      ..setActive(true);
    addTearDown(overlay.dispose);
    await pumpEventQueue();
    final ref = wire.scope;
    final pending = wire.registrations.last;
    expect(wire.currentTarget, menuTarget);
    hide();
    overlay.setActive(false);
    wire.holdRegistration = false;
    wire.reply(pending, {'scopeRef': ref});
    await pumpEventQueue();
    expect(
      wire.closes.where((request) => request.payload['scopeRef'] == ref),
      hasLength(1),
    );
    expect(wire.currentTarget, desktopTarget);
    expect(wire.reads, hasLength(2));
    expect(desktop.status, OrganizationActivityStatus.ready);
  });
}

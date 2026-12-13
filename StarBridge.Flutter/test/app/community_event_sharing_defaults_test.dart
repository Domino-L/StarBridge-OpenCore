import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';

import '../features/settings/community_sharing_test.dart'
    show SharingFixture, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart' as events;
import 'community_sharing_flow_test.dart' show Harness;

const _roomOff = {'enabled': false, 'selectedTypes': 47};
const _eventOff = {'enabled': false, 'selectedTypes': 8};
const _eventOn = {'enabled': true, 'selectedTypes': 47};

class _AppliedSharingFixture extends SharingFixture {
  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async => PrivacyPublicationView(
    publicationState,
    revision: this.revision,
    firstUseRequired: false,
  );
}

void main() {
  const cases = [
    (
      // 调度 12-06 + D93: after any user choice (revision > 0) with the global
      // switch off, background defaults neither open it nor add a missing row.
      description: 'JOIN-SHARING FIX6: user-closed publication adds no missing event row',
      eventOff: false,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: false,
      otherOn: false,
      roomOn: false,
    ),
    (
      description: 'CONSENT-STATE #19: preserves an explicit event refusal',
      eventOff: true,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: false,
      otherOn: false,
      roomOn: false,
    ),
    (
      description: 'CONSENT-STATE #19: honors a saved organization refusal with no event row',
      eventOff: false,
      eventOn: false,
      scopeOff: true,
      revision: 3,
      publication: false,
      otherOn: false,
      roomOn: false,
    ),
    (
      description: 'CONSENT-STATE #19: preserves an existing enabled event row',
      eventOff: false,
      eventOn: true,
      scopeOff: false,
      revision: 3,
      publication: true,
      otherOn: false,
      roomOn: false,
    ),
    (
      description: 'JOIN-SHARING FIX6: publishes a missing event row once while publication is on',
      eventOff: false,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: true,
      otherOn: true,
      roomOn: false,
    ),
    (
      description: 'CONSENT-STATE #19: publication on preserves an organization refusal',
      eventOff: false,
      eventOn: false,
      scopeOff: true,
      revision: 3,
      publication: true,
      otherOn: true,
      roomOn: false,
    ),
    (
      description: 'CONSENT-STATE #19: publication on preserves an explicit event refusal',
      eventOff: true,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: true,
      otherOn: true,
      roomOn: false,
    ),
    (
      // Review r10: an older Host could store publication on with every scope
      // off; that historical snapshot never authorizes automatic rows.
      description: 'JOIN-SHARING FIX6: historical all-off publication adds no missing event row',
      eventOff: false,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: true,
      otherOn: false,
      roomOn: false,
    ),
    (
      description: 'CX-074: room-only effective scope adds a missing event row exactly once',
      eventOff: false,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: true,
      otherOn: false,
      roomOn: true,
    ),
    (
      description: 'CX-074: publication off with saved effective scopes adds no missing event row',
      eventOff: false,
      eventOn: false,
      scopeOff: false,
      revision: 3,
      publication: false,
      otherOn: true,
      roomOn: true,
    ),
  ];
  for (final scenario in cases) {
    testWidgets(scenario.description, (tester) async {
      final eventHost = events.Harness()..joinedAt = membershipTime;
      final room = scenario.roomOn ? _eventOn : _roomOff;
      final originalRows = [
        {'code': 'A', 'joinedAt': membershipTime,
          'choice': scenario.otherOn ? _eventOn : _eventOff},
        if (scenario.eventOff)
          {'code': 'B', 'joinedAt': membershipTime, 'choice': _eventOff},
        if (scenario.eventOn)
          {
            'code': 'B',
            'joinedAt': membershipTime,
            'choice': {'enabled': true, 'selectedTypes': 8},
          },
      ];
      eventHost.snapshot = {
        'schemaVersion': 1,
        'revision': scenario.revision,
        'operationId': '0123456789abcdef0123456789abcdef',
        'appliedAt': '2026-09-30T00:00:00Z',
        'publicationEnabled': scenario.publication,
        'settings': {'room': room, 'communities': originalRows},
      };
      final h = await Harness.create(
        tester,
        fixture: _AppliedSharingFixture(),
        eventSession: eventHost.session,
      );
      h.port.targets = CommunitySharingTargets(
        communities: [target('A'), target('B')],
      );
      h.port.settings = h.port.settings.copyWith(
        communities: [
          target('A').choice(fields: 1),
          target('B').choice(fields: scenario.scopeOff ? 0 : 15),
        ],
      );
      await h.controller.refresh();
      await h.settle(tester);
      for (var i = 0; i < 2; i++) {
        h.memberships.value++;
        await tester.pump(const Duration(milliseconds: 100));
        await h.settle(tester);
      }
      expect(h.port.writes, 0);
      expect(h.port.applies, 0);
      if (scenario.eventOff || scenario.eventOn || scenario.scopeOff ||
          !(scenario.publication && (scenario.otherOn || scenario.roomOn))) {
        expect(eventHost.writes, isEmpty);
        expect(eventHost.snapshot['settings'], {
          'room': room,
          'communities': originalRows,
        });
      } else {
        final write = eventHost.writes.single.payload;
        expect(write['expectedRevision'], scenario.revision);
        expect(write['expectedPublicationRevision'], h.port.revision);
        expect(write['publicationEnabled'], isTrue);
        expect(write['settings'], {
          'room': room,
          'communities': [
            ...originalRows,
            {'code': 'B', 'joinedAt': membershipTime, 'choice': _eventOn},
          ],
        });
      }
      await h.dispose(tester);
      await tester.runAsync(eventHost.close);
    });
  }
}

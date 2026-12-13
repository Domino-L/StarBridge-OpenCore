import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import 'event_sharing_controller_test.dart' show Harness;

void main() {
  for (final expired in [
    (code: 'LEFT', joinedAt: Harness.joined),
    (code: 'B', joinedAt: '2026-08-01T00:00:00Z'),
  ]) {
    test('CX-074: only expired scope ${expired.code} cannot authorize a missing row', () async {
      final h = Harness();
      addTearDown(h.close);
      const on = EventSharingChoice(enabled: true, selectedTypes: 47);
      const off = EventSharingChoice(enabled: false, selectedTypes: 8);
      final settings = {
        'room': off.toJson(),
        'communities': [
          {'code': expired.code, 'joinedAt': expired.joinedAt, 'choice': on.toJson()},
        ],
      };
      h.snapshot = {
        'schemaVersion': 1,
        'revision': 3,
        'operationId': '0123456789abcdef0123456789abcdef',
        'appliedAt': '2026-09-30T00:00:00Z',
        'publicationEnabled': true,
        'settings': settings,
      };
      await h.ready();
      // The automatic operation acknowledges a no-op without writing a row.
      expect(await h.controller.saveJoinedCommunityChoice(
        CommunitySharingTarget(code: 'B', name: 'B', joinedAt: Harness.joined),
        on,
        preserveExisting: true,
        expectedPublicationRevision: 7,
      ), isTrue);
      expect(h.writes, isEmpty);
      expect(h.snapshot['settings'], settings);
    });
  }
  test(
    'CONSENT-STATE #18: missing row save excludes departed memberships',
    () async {
      final h = Harness();
      addTearDown(h.close);
      const on = EventSharingChoice(enabled: true, selectedTypes: 47);
      const off = EventSharingChoice(enabled: false, selectedTypes: 8);
      // A current membership keeps an effective scope, so automatic missing
      // rows are authorized (review r10); departed rows never count.
      final retained = {
        'code': 'a',
        'joinedAt': Harness.joined,
        'choice': on.toJson(),
      };
      h.snapshot = {
        'schemaVersion': 1,
        'revision': 3,
        'operationId': '0123456789abcdef0123456789abcdef',
        'appliedAt': '2026-09-30T00:00:00Z',
        'publicationEnabled': true,
        'settings': {
          'room': off.toJson(),
          'communities': [
            retained,
            {'code': 'LEFT', 'joinedAt': Harness.joined, 'choice': on.toJson()},
            // Same code with an expired membership must not survive either.
            {
              'code': 'B',
              'joinedAt': '2026-08-01T00:00:00Z',
              'choice': on.toJson(),
            },
          ],
        },
      };
      await h.ready();
      h.beforeSave = () async {
        final rows =
            (h.writes.last.payload['settings'] as Map)['communities'] as List;
        h.failSave = rows.any(
          (dynamic row) =>
              row['code'] == 'LEFT' || row['joinedAt'] != Harness.joined,
        );
        h.failCode = 'events.membership_changed';
      };
      expect(
        await h.controller.saveJoinedCommunityChoice(
          CommunitySharingTarget(
            code: 'B',
            name: 'B',
            joinedAt: Harness.joined,
          ),
          on,
          preserveExisting: true,
          expectedPublicationRevision: 7,
        ),
        isTrue,
      );
      expect(h.writes, hasLength(1));
      expect(h.writes.single.payload['expectedPublicationRevision'], 7);
      expect(h.writes.single.payload['settings'], {
        'room': off.toJson(),
        'communities': [
          retained,
          {'code': 'B', 'joinedAt': Harness.joined, 'choice': on.toJson()},
        ],
      });
      expect(h.controller.choice('B'), on);
      expect(h.controller.error, isNull);
    },
  );
}

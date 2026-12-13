import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rank_settings.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../communities/bridge_communities_test.dart' show CommunityHarness;
import '../friends/social_layout_test.dart' show size;
import 'official_fleet_governance_management_test.dart'
    show ManagementFake, sample, source, templates;

void main() {
  testWidgets(
    'rank permissions negotiate activities, then save through the bridge',
    (tester) async {
      size(tester, const Size(1200, 760));
      final legacy = sample('cxgov-ranks');
      final page = {
        ...legacy,
        'policyRevision': 12,
        'write': {'state': 'allowed', 'reason': 'fixture'},
        'rows': [
          {
            'rankValue': 1,
            'announcements': false,
            'rally': false,
            'audit': false,
            'polls': false,
            'events': true,
          },
          for (final row in governanceRows(legacy['rows']))
            {...row, 'polls': true, 'events': false},
        ],
      };
      const rankRead = 'officialFleet.readRankPolicy';
      const rankWrite = 'officialFleet.writeRankPolicy';
      final responses = <String, Map<String, Object?>>{
        rankRead: page,
        rankWrite: {'schemaVersion': 1, 'state': 'accepted'},
      };
      final host = CommunityHarness(
        capabilities: [activityScopeMethod, rankRead, rankWrite],
        responses: responses,
        holdNames: const {rankWrite},
      );
      addTearDown(host.close);
      final port = BridgeOfficialFleetGovernanceManagement(
        host.adapter,
        const Stream.empty(),
      );
      final initial = await port.read('readRankPolicy', source);
      await tester.pumpWidget(
        scopedApp(
          OfficialFleetRankSettings(
            port: port,
            source: source,
            initial: initial,
            onAuthorityRead: () async {},
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-1-polls')));
      await tester.tap(find.byKey(const Key('rank-1-events')));
      // D11: save is enabled only after the edit is built.
      await tester.pump();
      await tester.tap(find.byKey(const Key('rank-save')));
      await tester.pump();
      expect(
        host.requests.where((request) => request.name == activityScopeMethod),
        isEmpty,
      );
      final read = host.requests.firstWhere(
        (r) => r.name == 'officialFleet.readRankPolicy',
      );
      expect(read.payload['include'], ['activitiesV1']);
      final write = host.requests.singleWhere(
        (r) => r.name == 'officialFleet.writeRankPolicy',
      );
      expect(write.payload['expectedPolicyRevision'], 12);
      expect(
        governanceRows(write.payload['rows']).first,
        containsPair('polls', true),
      );
      expect(
        governanceRows(write.payload['rows']).first,
        containsPair('events', false),
      );
      responses[rankRead] = {
        ...page,
        'policyRevision': 13,
        'rows': write.payload['rows'],
      };
      // An accepted receipt echoes this save and moves the revision on by one.
      responses[rankWrite] = {
        'schemaVersion': 1,
        'state': 'accepted',
        'operationId': write.payload['operationId'],
        'policyRevision': 13,
        'auditSequence': 13,
      };
      await host.reply(write);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Checkbox>(find.byKey(const Key('rank-1-polls'))).value,
        isTrue,
      );
      expect(
        tester.widget<Checkbox>(find.byKey(const Key('rank-1-events'))).value,
        isFalse,
      );
      expect(host.requests.where((r) => r.name == read.name), hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('governance accepts the four and six capability projections', () {
    for (final activity in [false, true]) {
      final capabilities = [
        ...OrganizationGovernanceContext.capabilityKeys,
        'rally.manage',
        if (activity) ...governanceActivityPermissions,
      ];
      final context = OrganizationGovernanceContext.parse({
        'schemaVersion': 1,
        'sourceRef': source,
        'policyRevision': 1,
        'capabilities': [
          for (final capability in capabilities)
            {'capability': capability, 'state': 'allowed', 'reason': 'fixture'},
        ],
        'rootAuthority': {
          'providerState': 'observed',
          'controls': [
            for (final action in OrganizationGovernanceContext.rootKeys)
              {'action': action, 'state': 'denied', 'reason': 'fixture'},
          ],
        },
      }, source);
      expect(context.capabilities, hasLength(activity ? 6 : 4));
      final rolePage = templates();
      rolePage['creationCapabilities'] = [
        ...(rolePage['creationCapabilities'] as List),
        if (activity)
          for (final capability in governanceActivityPermissions)
            {'capability': capability, 'state': 'allowed', 'reason': 'fixture'},
      ];
      expect(
        governanceRolePermissionKeys(rolePage).contains('polls.create'),
        activity,
      );
    }
  });

  for (final activity in [false, true]) {
    testWidgets('rank 1 has only the activity cells with activity=$activity', (
      tester,
    ) async {
      size(tester, const Size(1200, 760));
      final port = ManagementFake();
      final legacy = sample('cxgov-ranks');
      final rows = governanceRows(legacy['rows']);
      final page = {
        ...legacy,
        'rows': activity
            ? [
                {
                  'rankValue': 1,
                  'announcements': false,
                  'rally': false,
                  'audit': false,
                  'polls': false,
                  'events': true,
                },
                for (final row in rows)
                  {...row, 'polls': true, 'events': false},
              ]
            : rows,
      };
      validateGovernanceRead('readRankPolicy', page);
      await tester.pumpWidget(
        scopedApp(
          OfficialFleetRankSettings(
            port: port,
            source: source,
            initial: page,
            onAuthorityRead: () async {},
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pump();
      final poll = find.byKey(const Key('rank-1-polls'));
      expect(poll, activity ? findsOneWidget : findsNothing);
      expect(
        find.byKey(const Key('rank-1-events')),
        activity ? findsOneWidget : findsNothing,
      );
      expect(find.byKey(const Key('rank-1-announcements')), findsNothing);
      expect(find.byKey(const Key('rank-1-rally')), findsNothing);
      expect(find.byKey(const Key('rank-1-audit')), findsNothing);
      expect(find.text('发起投票'), activity ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      await port.changes.close();
    });
  }
}

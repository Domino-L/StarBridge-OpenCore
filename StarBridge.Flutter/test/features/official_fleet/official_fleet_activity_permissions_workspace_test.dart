import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/common/organization_governance_settings.dart';
import 'package:starbridge_flutter/features/communities/bridge_communities.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_copy.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_workspace.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_activity_wire.dart';
import 'official_fleet_governance_test_support.dart' show pump, sample, source;

const _rankRead = 'officialFleet.readRankPolicy';
const _title = '活动权限';
const _saveKey = Key('community-activity-permissions-save');

class _Authority
    implements
        OrganizationGovernancePort,
        OfficialFleetGovernanceManagementProvider {
  _Authority(this.management, {required this.delegate});

  @override
  final BridgeOfficialFleetGovernanceManagement management;
  final bool delegate;

  @override
  bool get available => true;

  @override
  bool get canActivate => false;

  @override
  Stream<void> get invalidations => management.invalidations;

  @override
  Future<OrganizationGovernanceContext> read(String source) async {
    final body = sample('context-never-activated.bridge');
    body['role'] = 'leader';
    body['rootAuthority'] = {
      'providerState': 'observed',
      'controls': [
        for (final key in OrganizationGovernanceContext.rootKeys)
          {
            'action': key,
            'state': key == 'delegate' && delegate ? 'allowed' : 'denied',
            'reason': 'fixture',
          },
      ],
    };
    return OrganizationGovernanceContext.parse(body, source);
  }

  @override
  Future<OrganizationActivationOutcome> setActivation(
    String sourceRef, {
    required bool active,
    required String operationId,
    required int expectedPolicyRevision,
  }) async => throw UnsupportedError('Activation is not available');

  @override
  Future<void> close() async {}
}

Future<ActivityWire> _open(
  WidgetTester tester, {
  bool editable = true,
  bool readCapability = true,
  bool fleetCapability = true,
  bool visible = true,
  bool delegate = true,
  bool cold = false,
}) async {
  final wire = ActivityWire();
  wire.session.acceptHostCapabilities([
    ...wire.session.hostCapabilities.where(
      (name) => readCapability || name != activityPermissionRead,
    ),
    if (fleetCapability) activityFleetPermissionsCapability,
    _rankRead,
    'officialFleet.readMemberRoles',
  ]);
  if (!visible) {
    ActivityProtocol.of(wire.session).rememberBlock('activities.unavailable');
  }
  final transport = BridgeCommunities(wire.session);
  final port = _Authority(
    BridgeOfficialFleetGovernanceManagement(transport, const Stream.empty()),
    delegate: delegate,
  );
  addTearDown(() async {
    await transport.close();
    await wire.session.close();
  });
  final grant = {
    'code': 'FLEET-SID',
    'revision': '2',
    'fingerprint': 'rank-mask-v1-1',
    'roleKeys': ['1'],
    'editableRoleKeys': [
      if (editable) ...['1', '2', '3', '4', '5', '6'],
    ],
    'editableMemberIds': <String>[],
    'memberOverrides': <Object>[],
  };
  var attached = !cold;
  wire.readBody = (_) {
    attached = true;
    return {'complete': true, 'organizations': <Object>[]};
  };
  wire.other = (request) {
    switch (request.name) {
      case _rankRead:
        wire.reply(request, sample('cxgov-ranks'));
      case activityPermissionRead:
        wire.reply(
          request,
          grant,
          error: attached ? null : 'activities.unavailable',
        );
      case activityPermissionSave:
        wire.reply(request, {
          ...grant,
          'revision': '3',
          'fingerprint': 'rank-mask-v1-3',
          'roleKeys': ['1', '2'],
        });
      default:
        throw StateError('Unexpected request ${request.name}');
    }
  };
  await pump(
    tester,
    OfficialFleetGovernanceWorkspace(
      port: port,
      source: source,
      onAuthorityRead: (_) {},
      builder: (panes, accept, unavailable) => Builder(
        builder: (context) => SizedBox(
          height: 1000,
          child: OrganizationGovernanceSettings(
            port: port,
            sourceRef: source,
            name: 'Fleet',
            onBack: () async {},
            onAuthorityRead: accept,
            onAuthorityUnavailable: unavailable,
            mainFleet: true,
            label: (key) => fleetGovernanceText(context, key),
            panesAfter: panes,
          ),
        ),
      ),
    ),
  );
  final entry = find.byKey(
    const Key('official-fleet-settings-nav-memberManagement'),
  );
  if (delegate) {
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }
  return wire;
}

Future<void> _selectPermissions(WidgetTester tester) async {
  expect(find.text(_title), findsOneWidget);
  await tester.tap(find.text(_title));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('fleet permissions can initialize a detached activity module', (
    tester,
  ) async {
    final wire = await _open(tester, cold: true);
    await _selectPermissions(tester);
    expect(find.text('活动权限'), findsOneWidget);
    expect(find.text('活动权限设置'), findsNothing);
    final read = wire.reads.single;
    expect(read.payload['scopeRef'], wire.scope);
    expect(find.byType(CheckboxListTile), findsNWidgets(6));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fleet permissions read the fleet scope and save edited ranks', (
    tester,
  ) async {
    final wire = await _open(tester);
    expect(wire.registrations, isEmpty);
    await _selectPermissions(tester);
    final scope = wire.registrations.single;
    expect(scope.payload['scopeType'], 'OFFICIAL_FLEET');
    expect(scope.payload['scopeId'], '7');
    final read = wire.requests.singleWhere(
      (r) => r.name == activityPermissionRead,
    );
    expect(read.payload['scopeRef'], wire.scope);
    expect(read.payload.containsKey('memberOffset'), isFalse);
    expect(find.byType(CheckboxListTile), findsNWidgets(6));
    expect(
      find.byKey(const Key('community-activity-new-individual')),
      findsNothing,
    );
    await tester.tap(find.text('职级 2'));
    await tester.pump();
    await tester.tap(find.byKey(_saveKey));
    await tester.pumpAndSettle();
    final BridgeEnvelope save = wire.requests.singleWhere(
      (r) => r.name == activityPermissionSave,
    );
    expect(save.payload['scopeRef'], wire.scope);
    expect(save.payload['activityPermissions'], {
      'expectedRevision': '2',
      'expectedFingerprint': 'rank-mask-v1-1',
      'roleKeys': ['1', '2'],
      'memberOverrides': [],
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fleet grants without editable ranks are read-only', (
    tester,
  ) async {
    await _open(tester, editable: false);
    await _selectPermissions(tester);
    final ranks = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(ranks, hasLength(6));
    expect(ranks.every((rank) => rank.onChanged == null), isTrue);
    expect(find.text('只有职级 1 可以修改活动权限。'), findsOneWidget);
    expect(find.byKey(_saveKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the fleet pane requires the permission read capability', (
    tester,
  ) async {
    final wire = await _open(tester, readCapability: false);
    expect(find.text(_title), findsNothing);
    wire.session.acceptHostCapabilities([
      ...wire.session.hostCapabilities,
      activityPermissionRead,
    ]);
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
  });

  // Review P2-1: a Host that sends the permission methods to the relay has no
  // main fleet grants, so the pane stays hidden and nothing is read.
  testWidgets('the fleet pane requires the fleet permissions capability', (
    tester,
  ) async {
    final wire = await _open(tester, fleetCapability: false);
    expect(find.text(_title), findsNothing);
    expect(wire.registrations, isEmpty);
    expect(wire.reads, isEmpty);
    expect(
      wire.requests.where((r) => r.name == activityPermissionRead),
      isEmpty,
    );
    wire.session.acceptHostCapabilities([
      ...wire.session.hostCapabilities,
      activityFleetPermissionsCapability,
    ]);
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('the fleet pane follows activity visibility', (tester) async {
    final wire = await _open(tester, visible: false);
    expect(find.text(_title), findsNothing);
    ActivityProtocol.of(wire.session).block.value = null;
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('the fleet pane requires governance delegation', (tester) async {
    await _open(tester, delegate: false);
    expect(find.text(_title), findsNothing);
  });
}

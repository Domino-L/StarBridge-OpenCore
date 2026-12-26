import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_governance_management.dart';

const source = 'officialFleet:7';
final target = 'a' * 64;
GovernanceRow sample(String name) => jsonDecode(
  File('test/fixtures/official_fleet_governance/$name.json').readAsStringSync(),
) as GovernanceRow;
Object? withoutNulls(Object? value) => value is Map
    ? {
        for (final entry in value.entries)
          if (entry.value != null)
            entry.key as String: withoutNulls(entry.value),
      }
    : value is List
    ? value.map(withoutNulls).toList()
    : value;
GovernanceRow memberPage() => {
  ...sample('cxgov-member-relay')..remove('targetSubject'),
  'targetRef': target,
};
GovernanceRow templates({bool closed = false}) => {
  ...withoutNulls(sample('cxgov-templates-legacy')) as GovernanceRow,
  'roles': [
    {
      'roleRef': '2' * 32,
      'roleKey': 'rally-lead',
      'permissionVersion': 1,
      'metadataRevision': 1,
      'enabled': true,
      'metadata': {
        'displayName': '召集员',
        'description': '',
        'color': '#123456',
        'sortOrder': 0,
      },
      'permissions': [
        {'capability': 'audit.view', 'canUse': true, 'canDelegate': false},
      ],
    },
  ],
  'creationCapabilities': [
    for (final key in governancePermissions)
      {
        'capability': key,
        'state': closed && key == 'rally.manage' ? 'unavailable' : 'allowed',
        'reason': closed && key == 'rally.manage'
            ? 'rankPolicyWritesDisabled'
            : 'explicitRootDelegation',
      },
  ],
};
GovernanceRow member({bool self = false, int? rank}) => {
  'memberRef': self ? 'b' * 64 : target,
  'callsign': self ? '本人' : '成员甲',
  if (self) 'isSelf': true,
  'officialRankValue': ?rank,
};

class ManagementFake
    implements
        OfficialFleetGovernanceManagementPort,
        OfficialFleetMembersSummaryPort {
  final queries = <OfficialFleetMemberDirectoryQuery>[];
  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery query,
  ) async {
    queries.add(query);
    final page = pages['getMembers']!;
    const unknown = OfficialFleetMemberField(
      OfficialFleetMemberFieldState.unknown,
    );
    final rows = governanceRows(page['members']);
    final members = [
      for (final row in rows)
        OfficialFleetMember(
          memberRef: row['memberRef'] as String,
          callsign: row['callsign'] as String,
          gameId: '',
          officialRankName: row['organizationRank'] as String? ?? '领航员',
          officialRankValue: row['officialRankValue'] as int?,
          presence: OfficialFleetMemberPresence.unknown,
          server: unknown,
          ship: unknown,
          location: unknown,
          starBridgeConnected: null,
          isSelf: row['isSelf'] == true,
          officialFleetRoleEditable: row['officialFleetRoleEditable'] as bool?,
          officialFleetRoleEditReason:
              row['officialFleetRoleEditReason'] as String?,
        ),
    ];
    return OfficialFleetMemberDirectorySnapshot.available(
      query: query,
      members: members,
      totalCount: members.length,
      onlineCount: null,
      inGameCount: null,
      totalPages: page['totalPages'] as int? ?? 1,
    );
  }

  final changes = StreamController<void>.broadcast(sync: true);
  Set<String>? commands;
  final reads = <(String, GovernanceRow)>[];
  final writes = <(String, GovernanceRow)>[];
  final outcomes = <String>[];
  Future<String> Function(String, GovernanceRow)? onWrite;
  final pages = <String, GovernanceRow>{
    'readRankPolicy': sample('cxgov-ranks'),
    'readMemberRoles': memberPage(),
    'readGovernanceAudit': sample('cxgov-audit'),
    'readRoleTemplates': templates(),
    'getMembers': {
      'schemaVersion': 1,
      'sourceRef': source,
      'members': [member(), member(self: true)],
      'totalPages': 1,
    },
  };
  Completer<GovernanceRow>? held;
  int inFlight = 0, maximum = 0;
  @override
  Stream<void> get invalidations => changes.stream;
  @override
  bool supports(String command) => commands?.contains(command) ?? true;
  @override
  Future<GovernanceRow> read(
    String command,
    String source, [
    GovernanceRow args = const {},
  ]) async {
    reads.add((command, {...args}));
    if (readError case final error?) throw error;
    if (command == 'readMemberRoles' && held != null) {
      ++inFlight;
      if (inFlight > maximum) maximum = inFlight;
      try {
        return {...await held!.future, 'targetRef': args['targetRef']};
      } finally {
        --inFlight;
      }
    }
    if (command == 'readMemberRoles' &&
        args['targetRef'] != null &&
        args['targetRef'] != target) {
      return {...pages[command]!, 'targetRef': args['targetRef'], 'grants': []};
    }
    return pages[command]!;
  }

  @override
  Future<String> write(
    String command,
    String source,
    GovernanceRow intent,
  ) async {
    writes.add((command, jsonDecode(jsonEncode(intent)) as GovernanceRow));
    if (onWrite != null) return onWrite!(command, intent);
    return outcomes.isEmpty ? 'accepted' : outcomes.removeAt(0);
  }

  final outcomeQueries = <String>[];
  String templateOutcome = 'accepted';
  Object? readError;
  @override
  Future<String> roleTemplateOutcome(String source, String requestId) async {
    outcomeQueries.add(requestId);
    return templateOutcome;
  }
}

class AuthorityFake
    implements
        OrganizationGovernancePort,
        OfficialFleetGovernanceManagementProvider {
  AuthorityFake(this.management, {this.delegate = false, this.audit = false});
  @override
  final ManagementFake management;
  bool delegate, audit;
  int reads = 0;
  @override
  bool get available => true;
  @override
  bool get canActivate => true;
  @override
  Stream<void> get invalidations => management.invalidations;
  @override
  Future<OrganizationGovernanceContext> read(String source) async {
    ++reads;
    final row = sample('context-never-activated.bridge');
    row['capabilities'] = [
      for (final key in OrganizationGovernanceContext.capabilityKeys)
        {
          'capability': key,
          'state': key == 'audit.view' && audit ? 'allowed' : 'denied',
          'reason': 'notGranted',
        },
    ];
    row['rootAuthority'] = {
      'providerState': 'observed',
      'controls': [
        for (final key in OrganizationGovernanceContext.rootKeys)
          {
            'action': key,
            'state': key == 'delegate' && delegate ? 'allowed' : 'denied',
            'reason': 'notGranted',
          },
      ],
    };
    return OrganizationGovernanceContext.parse(row, source);
  }

  @override
  Future<OrganizationActivationOutcome> setActivation(
    String sourceRef, {
    required bool active,
    required String operationId,
    required int expectedPolicyRevision,
  }) async => const OrganizationActivationOutcome('accepted');
  @override
  Future<void> close() async {}
}

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  Size window = const Size(1400, 1100),
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('zh', 'CN'),
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpDialog(WidgetTester tester, Widget dialog) async {
  await pump(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => dialog,
        ),
        child: const Text('打开'),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

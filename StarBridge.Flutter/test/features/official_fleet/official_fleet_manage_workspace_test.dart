import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/common/organization_announcement_management_port.dart';
import 'package:starbridge_flutter/features/common/organization_communication.dart';
import 'package:starbridge_flutter/features/common/organization_communication_port.dart';
import 'package:starbridge_flutter/features/common/organization_hangar_sharing.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_manage_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/settings/organization_personal_settings.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';

import '../settings/official_runtime_privacy_test.dart'
    show OfficialPrivacyFixture;

import '../common/organization_announcement_management_session_test.dart'
    show FixtureManagementPort;
import '../communities/community_announcements_controller_test.dart'
    show AnnouncementsFake;
import '../friends/social_layout_test.dart' show app, size;
import 'official_fleet_governance_management_test.dart'
    show AuthorityFake, ManagementFake, sample;

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/standard_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/common/organization_governance_settings.dart';

// The left-hand structure: panes only for who may use them.
Future<void> _pump(
  WidgetTester tester, {
  List<OrganizationGovernancePane> before = const [],
  List<OrganizationGovernancePane> after = const [],
  Size size = const Size(1400, 900),
}) async {
  tester.view.physicalSize = size;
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
      home: Scaffold(
        body: OrganizationGovernanceSettings(
          port: const UnavailableOrganizationGovernance(),
          sourceRef: 'officialFleet:7',
          name: 'Fleet',
          onBack: () async {},
          panesBefore: before,
          panesAfter: after,
          initialPane: before.isEmpty ? 'permissions' : before.first.id,
          permissionsGroup: 'team',
          label: (key) => key,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

OrganizationGovernancePane _pane(String id) => OrganizationGovernancePane(
  id: id,
  icon: StandardIconSemantic.dashboard,
  builder: (select) => TextButton(
    key: ValueKey('go-$id'),
    onPressed: () => select('permissions'),
    child: Text('body-$id'),
  ),
);

class _WorkspaceAuthority extends AuthorityFake {
  _WorkspaceAuthority(super.management) : super(delegate: true, audit: true);

  @override
  Future<OrganizationGovernanceContext> read(String source) async {
    final value = await super.read(source);
    return OrganizationGovernanceContext.parse({
      ...sample('context-never-activated.bridge'),
      'capabilities': [
        for (final decision in value.capabilities)
          {
            'capability': decision.key,
            'state': decision.key == 'announcements.manage'
                ? 'allowed'
                : decision.state.name,
            'reason': decision.key == 'announcements.manage'
                ? 'explicitRootControl'
                : decision.reason,
          },
      ],
      'rootAuthority': {
        'providerState': value.rootProviderState,
        'controls': [
          for (final decision in value.rootControls)
            {
              'action': decision.key,
              'state': decision.state.name,
              'reason': decision.reason,
            },
        ],
      },
    }, source);
  }
}

class _WorkspaceAnnouncements extends AnnouncementsFake
    implements OrganizationCommunicationPort {
  @override
  bool get chatAvailable => false;
  @override
  bool get announcementsAvailable => true;
  @override
  Future<OrganizationCommunicationContext> open() async =>
      OrganizationCommunicationContext('a' * 32, 'Fleet');
  @override
  Future<void> close() => changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AnnouncementManagement extends FixtureManagementPort {
  @override
  Future<OrganizationAnnouncementEditor> readEditor(String sourceRef) async =>
      OrganizationAnnouncementEditor.parse({
        'schemaVersion': 1,
        'state': 'available',
        'sourceRef': sourceRef,
        'editRef': 'e' * 32,
        'revision': 30,
        'allowedActions': ['publish'],
        'current': null,
      }, sourceRef);
}

class _WorkspaceRally extends Fake implements OfficialFleetRallyPort {
  @override
  bool get available => true;
  @override
  Future<OfficialFleetRallySnapshot> read(
    String sourceRef, {
    required bool online,
  }) async => const OfficialFleetRallySnapshot(onlineCount: 1, rally: null);
  @override
  Future<OfficialFleetRallyEligibility> eligibility(String sourceRef) async =>
      const OfficialFleetRallyEligibility(
        canStart: true,
        onlineCount: 1,
        remainingThisHour: 2,
      );
}

class _Hangar extends Fake implements OrganizationHangarSharingPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get available => true;
}

void main() {
  Finder nav(String id) =>
      find.byKey(ValueKey('official-fleet-settings-nav-$id'));
  final permissions = find.byKey(
    const Key('official-fleet-governance-content'),
  );

  testWidgets(
    'main fleet settings groups personal and authorized team panes in order',
    (tester) async {
      size(tester, const Size(1440, 1000));
      const source = 'officialFleet:7';
      const fleet = OfficialFleetSummary(
        sourceRef: source,
        sid: 'TEST',
        name: 'Fleet',
        officialRankName: 'Commander',
        officialRankValue: 1,
      );
      final projection = OfficialFleetProjection.fromSnapshot(
        OfficialFleetSnapshot.available(
          fleet: fleet,
          freshness: OfficialFleetFreshness.live,
          resourceVersion: 1,
          observedAtUtc: DateTime.utc(2026),
        ),
      );
      final management = ManagementFake();
      final announcementPort = _AnnouncementManagement();
      final communication =
          OrganizationCommunication((_) => _WorkspaceAnnouncements())
            ..configureGovernance(
              owner: management,
              create: () => _WorkspaceAuthority(management),
            )
            ..configureAnnouncementManagement(
              owner: announcementPort,
              create: () => announcementPort,
            );
      final rally = OfficialFleetRallyController(
        _WorkspaceRally(),
        countedOnline: () => true,
      );
      addTearDown(management.changes.close);
      addTearDown(communication.dispose);
      addTearDown(rally.dispose);
      final privacy = LocalPrivacyController(OfficialPrivacyFixture());
      addTearDown(privacy.dispose);
      rally.bind(source);
      await communication.open(source);
      await rally.refresh(eligibility: true);
      await tester.pumpWidget(
        app(
          OrganizationPersonalSettings(
            privacy: privacy,
            notificationSources: () =>
                throw StateError('The notification pane is not selected'),
            child: OfficialFleetManageWorkspace(
              fleet: fleet,
              projection: projection,
              communication: communication,
              rally: rally,
              hangarSharingPort: _Hangar(),
              onBack: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final order = [
        nav('overview'),
        find.text('我自己'),
        nav('permissions'),
        nav('sharing'),
        nav('notifications'),
        find.text('团队管理'),
        nav('announcements'),
        nav('rally'),
        nav('memberManagement'),
      ];
      for (final id in ['roles', 'ranks', 'audit', 'activityPermissions']) {
        expect(nav(id), findsNothing);
      }
      for (final item in order) {
        expect(item, findsOneWidget);
      }
      final positions = order
          .map((item) => tester.getTopLeft(item).dy)
          .toList();
      expect(positions, orderedEquals(positions.toList()..sort()));
      expect(positions.toSet(), hasLength(order.length));
      expect(nav('privacy'), findsNothing);
      expect(
        find.byKey(const Key('organization-personal-result')),
        findsNothing,
      );
      await tester.tap(nav('sharing'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('organization-personal-result')),
        findsNothing,
      );
      final page = find.byType(SettingsPageLayout);
      expect(tester.widget<SettingsPageLayout>(page).title, fleet.name);
      expect(tester.widget<SettingsPageLayout>(page).leading, isNotNull);
      expect(
        tester.getTopLeft(page).dy -
            tester
                .getTopLeft(
                  find.byKey(const ValueKey('official-fleet-manage-sharing')),
                )
                .dy,
        24,
      );
      expect(find.byType(StarBridgeAlertDialog), findsNothing);
      final hangar = find.text('机库');
      await tester.ensureVisible(hangar);
      await tester.tap(hangar);
      await tester.pumpAndSettle();
      final dialog = find.byType(StarBridgeAlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.byKey(const Key('official-fleet-manage-sharing')),
        ),
        findsOneWidget,
      );
      await tester.tap(find.descendant(of: dialog, matching: find.text('关闭')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      final outcomes = find.byKey(
        const Key('official-fleet-announcement-outcomes'),
      );
      expect(outcomes, findsNothing);
      await tester.tap(nav('announcements'));
      await tester.pumpAndSettle();
      expect(outcomes, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      rally.bind(null);
    },
  );

  testWidgets('a narrow layout offers the sections in a list', (tester) async {
    await _pump(
      tester,
      before: [_pane('overview')],
      size: const Size(600, 900),
    );
    expect(
      find.byKey(const ValueKey('official-fleet-settings-category')),
      findsOneWidget,
    );
    expect(find.text('body-overview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with no extra pane the page is still the permissions read', (
    tester,
  ) async {
    await _pump(tester);
    expect(nav('permissions'), findsOneWidget);
    expect(permissions, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panes switch in place and can jump to permissions', (
    tester,
  ) async {
    await _pump(tester, before: [_pane('overview')], after: [_pane('sharing')]);
    expect(find.text('body-overview'), findsOneWidget);
    expect(permissions, findsNothing);
    await tester.tap(nav('sharing'));
    await tester.pumpAndSettle();
    expect(find.text('body-sharing'), findsOneWidget);
    await tester.tap(nav('overview'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('go-overview')));
    await tester.pumpAndSettle();
    expect(permissions, findsOneWidget);
  });

  testWidgets('a pane the viewer lost falls back instead of breaking', (
    tester,
  ) async {
    await _pump(tester, before: [_pane('overview'), _pane('announcements')]);
    await tester.tap(nav('announcements'));
    await tester.pumpAndSettle();
    expect(find.text('body-announcements'), findsOneWidget);
    await _pump(tester, before: [_pane('overview')]);
    expect(nav('announcements'), findsNothing);
    expect(find.text('body-overview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

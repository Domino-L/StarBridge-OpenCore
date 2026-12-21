import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/common/organization_governance_settings.dart';
import 'package:starbridge_flutter/features/common/organization_identity_card.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_role_settings.dart';

import 'polish_evidence_refresh_test.dart' show Port, app;
import 'official_fleet_governance_test_support.dart'
    show ManagementFake, source;

void main() {
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    testWidgets('main fleet stale refresh recovers $locale', (tester) async {
      final port = Port()..hold = Completer();
      addTearDown(port.close);
      await tester.pumpWidget(
        app(
          OrganizationGovernanceSettings(
            port: port,
            sourceRef: source,
            name: 'Fixture',
            mainFleet: true,
            onBack: () async {},
          ),
          locale,
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byType(OrganizationIdentityCard);
      expect(card, findsOneWidget);
      final stale = find.descendant(
        of: card,
        matching: find.byKey(const Key('governance-stale')),
      );
      expect(stale, findsOneWidget);
      expect(tester.widget<Text>(stale).data, switch (locale.languageCode) {
        'en' => 'Rank refresh needed',
        _ => locale.countryCode == 'TW' ? '等級待重新整理' : '等级待刷新',
      });
      final refresh = find.byKey(const Key('governance-refresh-evidence'));
      await tester.ensureVisible(refresh);
      await tester.tap(refresh);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(refresh).onPressed, isNull);
      expect(port.writes, 1);
      port.stale = false;
      port.hold!.complete(const OrganizationEvidenceRefreshResult('requested'));
      await tester.pumpAndSettle();
      expect(stale, findsNothing);
      expect(port.reads, 2);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('main fleet refresh failure keeps stale and existing feedback', (
    tester,
  ) async {
    final port = Port()
      ..result = const OrganizationEvidenceRefreshResult('unavailable');
    addTearDown(port.close);
    await tester.pumpWidget(
      app(
        OrganizationGovernanceSettings(
          port: port,
          sourceRef: source,
          name: 'Fixture',
          mainFleet: true,
          onBack: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final refresh = find.byKey(const Key('governance-refresh-evidence'));
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    final card = find.byType(OrganizationIdentityCard);
    expect(card, findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('governance-stale')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('等级待刷新')),
      findsOneWidget,
    );
    expect(find.text('没有确认刷新结果，请稍后手动重试。'), findsOneWidget);
    expect(port.reads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (reason, text) in [
    ('self', '不能设置自己的角色'),
    ('fixedRank', '此等级的角色固定'),
    ('rankInsufficient', '军衔不够'),
    ('evidenceStale', '等级待刷新'),
    ('noManagementPermission', '没有管理权限'),
    ('managementInactive', '舰队未启用管理'),
    (null, null),
  ]) {
    testWidgets('role entry consumes optional Host decision $reason', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final port = ManagementFake();
      addTearDown(port.changes.close);
      final page = port.pages['getMembers']!;
      final rows = page['members'] as List;
      // Only append optional fields; preserve the released fake's row values.
      port.pages['getMembers'] = {
        ...page,
        'members': [
          {
            ...rows.first as Map<String, Object?>,
            if (reason != null) ...{
              'officialFleetRoleEditable': false,
              'officialFleetRoleEditReason': reason,
            },
          },
        ],
      };
      await tester.pumpWidget(
        app(
          OfficialFleetRoleSettings(
            port: port,
            source: source,
            viewerIsLeader: true,
            onAuthorityRead: () async {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final action = tester
          .widgetList<StarBridgeActionButton>(
            find.byType(StarBridgeActionButton),
          )
          .singleWhere(
            (button) =>
                button.child is Text && (button.child as Text).data == '设置角色',
          );
      expect(action.onActivate == null, reason != null);
      if (text != null) expect(find.text(text), findsOneWidget);
      expect(port.writes, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

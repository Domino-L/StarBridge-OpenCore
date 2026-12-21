import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'official_runtime_privacy_test.dart' show OfficialPrivacyFixture;
import 'organization_notification_finders.dart';
import 'privacy_preview_test.dart'
    show fleetPrivacyTile, pumpFleetLeaveWorkspace;

Future<void> _tapFleetLeave(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  testWidgets('fleet notification changes confirm before switching sections', (
    tester,
  ) async {
    await pumpFleetLeaveWorkspace(tester);
    const notifications = ValueKey('official-fleet-settings-nav-notifications');
    const overview = ValueKey('official-fleet-settings-nav-overview');
    await _tapFleetLeave(tester, notifications);
    final notificationSwitches = find.descendant(
      of: find.byKey(const ValueKey('official-fleet-manage-notifications')),
      matching: find.byType(StarBridgeSwitch),
    );
    final quiet = organizationSwitch('officialFleet:7', 'quiet');
    final initial = tester.widget<StarBridgeSwitch>(quiet).value;
    await tester.ensureVisible(quiet);
    await tester.tap(quiet);
    await tester.pumpAndSettle();
    expect(tester.widget<StarBridgeSwitch>(quiet).value, !initial);

    const dialog = Key('organization-notification-draft-leave');
    await _tapFleetLeave(tester, overview);
    expect(find.byKey(dialog), findsOneWidget);
    await _tapFleetLeave(
      tester,
      const ValueKey('organization-notification-draft-leave-false'),
    );
    expect(quiet, findsOneWidget);
    expect(tester.widget<StarBridgeSwitch>(quiet).value, !initial);

    await _tapFleetLeave(tester, overview);
    expect(find.byKey(dialog), findsOneWidget);
    await _tapFleetLeave(
      tester,
      const ValueKey('organization-notification-draft-leave-true'),
    );
    expect(notificationSwitches, findsNothing);
    await _tapFleetLeave(tester, notifications);
    expect(tester.widget<StarBridgeSwitch>(quiet).value, initial);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fleet privacy leaves after the write without asking to save', (
    tester,
  ) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 15
      ..holdOfficialSave = Completer<void>();
    final privacy = await pumpFleetLeaveWorkspace(tester, port: port);
    const sharing = ValueKey('official-fleet-settings-nav-sharing');
    const overview = ValueKey('official-fleet-settings-nav-overview');
    await _tapFleetLeave(tester, sharing);
    final location = fleetPrivacyTile('location');
    await tester.tap(location);
    await tester.pump();
    expect(privacy.saving, isTrue);
    await tester.tap(find.byKey(overview));
    await tester.pump();
    final dialog = find.byKey(const Key('privacy-leave-dialog'));
    expect(dialog, findsNothing);
    expect(location, findsOneWidget);
    port.holdOfficialSave!.complete();
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(location, findsNothing);
    expect(privacy.officialDirty, isFalse);
    await _tapFleetLeave(tester, sharing);
    expect(privacy.officialScope?.fields, 11);
    expect(port.calls.where((c) => c == 'officialSave'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

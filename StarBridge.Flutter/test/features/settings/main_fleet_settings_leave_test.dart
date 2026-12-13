import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'privacy_preview_test.dart' show pumpFleetLeaveWorkspace;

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
    final quiet = notificationSwitches.first;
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

  testWidgets('fleet privacy changes confirm before switching sections', (
    tester,
  ) async {
    final privacy = await pumpFleetLeaveWorkspace(tester);
    const sharing = ValueKey('official-fleet-settings-nav-sharing');
    const overview = ValueKey('official-fleet-settings-nav-overview');
    await _tapFleetLeave(tester, sharing);
    final location = find.ancestor(
      of: find.byKey(const Key('privacy-official-fleet-location')),
      matching: find.byType(StarBridgeSwitch),
    );
    await tester.tap(location);
    await tester.pumpAndSettle();
    expect(privacy.officialDirty, isTrue);

    const dialog = Key('privacy-leave-dialog');
    await _tapFleetLeave(tester, overview);
    expect(find.byKey(dialog), findsOneWidget);
    expect(find.byKey(const Key('privacy-leave-save')), findsOneWidget);
    await _tapFleetLeave(tester, const Key('privacy-leave-cancel'));
    expect(location, findsOneWidget);
    expect(privacy.officialDirty, isTrue);

    await _tapFleetLeave(tester, overview);
    expect(find.byKey(dialog), findsOneWidget);
    await _tapFleetLeave(tester, const Key('privacy-leave-discard'));
    expect(location, findsNothing);
    expect(privacy.officialDirty, isFalse);
    await _tapFleetLeave(tester, sharing);
    expect(tester.widget<StarBridgeSwitch>(location).value, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

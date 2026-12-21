import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_preset.dart';

Finder organizationPresetControl(String ref) =>
    find.byKey(Key('notification-source-preset-$ref'));

Finder organizationSegment(String ref, String label) => find.descendant(
  of: organizationPresetControl(ref),
  matching: find.text(label),
);

OrganizationPreset selectedPreset(WidgetTester tester, String ref) => tester
    .widget<StarBridgeSegmentedControl<OrganizationPreset>>(
      find.ancestor(
        of: organizationPresetControl(ref),
        matching: find.byType(StarBridgeSegmentedControl<OrganizationPreset>),
      ),
    )
    .value;

Finder organizationSwitch(String ref, String item) => find.ancestor(
  of: find.byKey(Key('organization-$item-$ref')),
  matching: find.byType(StarBridgeSwitch),
);

bool switchValue(WidgetTester tester, String ref, String item) =>
    tester.widget<StarBridgeSwitch>(organizationSwitch(ref, item)).value;

Future<void> tapOrganizationControl(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

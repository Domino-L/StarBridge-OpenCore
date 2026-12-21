import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/runtime/silent_update_notice_surface.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../features/friends/social_layout_test.dart' show size;

void main() {
  // Run this in both compile configurations: the same workspace notice slot
  // belongs to the main shell, irrespective of its menu implementation.
  testWidgets('signed-out main shell owns the silent update notice slot', (
    tester,
  ) async {
    size(tester, const Size(1600, 1000));
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
    );
    addTearDown(composition.dispose);
    await tester.pumpWidget(
      scopedApp(
        StarBridgeShell(
          composition: composition,
          exampleSceneControl: const ExampleSceneControl.hidden(),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(StarBridgeShell),
        matching: find.byType(SilentUpdateNoticeSurface),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byType(StarBridgeShell),
        matching: find.byType(SilentUpdateNoticeSurface),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

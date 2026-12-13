import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

// Exercises the real shell -> activation -> binding -> native channel chain.
// A mock show reply proves delivery only, not HWND visibility or foreground.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  for (final kind in ['messages', 'friends', 'notifications']) {
    for (final warmupPending in [false, true]) {
      testWidgets(
        '$kind first cold click after sign-in, pending prepare=$warmupPending',
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
        (tester) async {
          size(tester, const Size(1600, 1000));
          final messenger = tester.binding.defaultBinaryMessenger;
          final channel = MethodChannel('starbridge/$kind-primary');
          final prepare = Completer<bool>();
          final shown = Completer<bool>();
          final calls = <String>[];
          final shows = <Map>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'prepare') return prepare.future;
            if (call.method == 'show') {
              shows.add(Map.of(call.arguments as Map));
              return shown.future;
            }
            return true;
          });
          final chrome = InMemoryShellChrome(
            initial: InMemoryShellChrome.connectedProjection.copyWith(
              accountSignedIn: false,
            ),
          );
          final composition = AppComposition.forTest(
            shellChrome: chrome,
            windowChrome: InMemoryWindowChrome(),
            accountPort: InMemoryAccountAdapter.forReview(
              AccountReviewState.signedIn,
            ),
          );
          addTearDown(() async {
            if (!prepare.isCompleted) prepare.complete(true);
            if (!shown.isCompleted) shown.complete(true);
            await tester.pumpWidget(const SizedBox());
            composition.dispose();
            messenger.setMockMethodCallHandler(channel, null);
          });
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
          final button = find.byKey(ValueKey('top-action-$kind'));
          expect(calls.where((method) => method == 'show'), isEmpty);

          chrome.replace(
            chrome.projection.value.copyWith(accountSignedIn: true),
          );
          // One frame installs the signed-in projection. No earlier click or
          // keyboard activation is allowed to prime this button's gesture.
          await tester.pump();
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(1, 1));
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(button));
          if (warmupPending) {
            await tester.pump(const Duration(milliseconds: 160));
            expect(calls.where((method) => method == 'prepare'), hasLength(1));
            expect(prepare.isCompleted, isFalse);
          }
          await mouse.down(tester.getCenter(button));
          // Deliver focus and modality rebuilds between down and up, as on
          // desktop; tester.tap without a frame would miss this boundary.
          await tester.pump();
          await mouse.up();
          await tester.pump();
          expect(
            shows,
            hasLength(1),
            reason: 'first click must reach native show',
          );
          final opening = shows.single['opening'];

          await mouse.down(tester.getCenter(button));
          await tester.pump();
          await mouse.up();
          await tester.pump();
          expect(shows, hasLength(1), reason: 'pending opening must be shared');

          shown.complete(true);
          prepare.complete(true);
          await tester.pumpAndSettle();
          final strings = AppStrings.of(
            tester.element(find.byType(StarBridgeShell)),
          );
          expect(
            find.text(strings.text('socialWindow.unavailable')),
            findsNothing,
          );
          expect(
            find.text(strings.text('socialWindow.signInRequired')),
            findsNothing,
          );

          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
            shows,
            hasLength(2),
            reason: 'an open window must receive focus',
          );
          expect(
            shows.last['opening'],
            opening,
            reason: 'reuse the same opening',
          );

          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('hidden', {'opening': opening}),
            ),
            (_) {},
          );
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(shows, hasLength(3));
          expect(shows.last['opening'], (opening as int) + 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

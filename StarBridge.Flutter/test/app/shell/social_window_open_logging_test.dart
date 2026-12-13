import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/diagnostics/frame_pace_log.dart';
import 'package:starbridge_flutter/app/diagnostics/social_window_open_diagnostics.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

// Writes start in the fake-async zone and finish on real IO; awaiting the
// queue inside runAsync alone deadlocks, so alternate real time and pumps.
Future<void> flushLog(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final kind in ['friends', 'notifications', 'messages']) {
    testWidgets(
      '$kind shell logs once after show; hidden time writes nothing',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        size(tester, const Size(1600, 1000));
        final directory = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('social-shell-log-'),
        ))!;
        final log = FramePaceLog(directory);
        SocialWindowOpenDiagnostics.testLog.value = log;
        final calls = <String>[];
        Object? opening;
        final channel = MethodChannel('starbridge/$kind-primary');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call.method);
            if (call.method == 'show') {
              opening = (call.arguments as Map)['opening'];
            }
            if (call.method == 'diagnose') {
              return {
                'sinceStartMs': 900,
                'mainActive': true,
                'nativeShown': true,
                'visible': true,
                'iconic': false,
                'foreground': true,
                'rectIntersectsMonitor': true,
                'ownerVisible': true,
                'ownerForeground': false,
              };
            }
            return true;
          },
        );
        final composition = AppComposition.forTest(
          shellChrome: InMemoryShellChrome(
            initial: InMemoryShellChrome.connectedProjection.copyWith(
              accountSignedIn: true,
            ),
          ),
          windowChrome: InMemoryWindowChrome(),
          accountPort: InMemoryAccountAdapter.forReview(
            AccountReviewState.signedIn,
          ),
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          composition.dispose();
          await flushLog(tester);
          await tester.runAsync(() => directory.delete(recursive: true));
          SocialWindowOpenDiagnostics.testLog.value = null;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          );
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
        expect(calls.where((c) => c == 'diagnose'), isEmpty);
        await tester.tap(find.byKey(ValueKey('top-action-$kind')));
        await tester.pumpAndSettle();
        await flushLog(tester);
        expect(calls.where((c) => c == 'show'), hasLength(1));
        expect(calls.indexOf('diagnose'), greaterThan(calls.indexOf('show')));
        final lines = await tester.runAsync(log.current.readAsLines);
        expect(lines, hasLength(1));
        final line = jsonDecode(lines!.single) as Map;
        expect(line['kind'], kind);
        expect(line['result'], 'opened');
        expect(line['source'], 'pointer');
        expect(line['nativeShown'], true);
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('hidden', {'opening': opening}),
          ),
          (_) {},
        );
        await tester.pump(const Duration(minutes: 2));
        await flushLog(tester);
        expect(await tester.runAsync(log.current.readAsLines), hasLength(1));
      },
    );
  }
}

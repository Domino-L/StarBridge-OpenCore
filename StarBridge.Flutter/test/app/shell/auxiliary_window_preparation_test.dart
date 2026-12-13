import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/auxiliary_window_preparation.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/shell/widgets/window_prepare_intent.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show size;

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final route in ['/friends', '/notifications', '/messages']) {
    testWidgets(
      '$route prepares again on hover after idle reclaim',
      variant: windows,
      (tester) async {
        final calls = <String>[];
        final preparation = AuxiliaryWindowPreparation();
        await tester.pumpWidget(_intent(preparation, calls, route));
        await tester.pump(const Duration(seconds: 10));
        expect(calls, isEmpty);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 1));
        await mouse.moveTo(tester.getCenter(find.byType(TextButton)));
        await tester.pump(const Duration(milliseconds: 149));
        expect(calls, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(calls, [route]);
        await mouse.moveTo(const Offset(1, 1));
        // The native window can be reclaimed while the same shell survives.
        await tester.pump(const Duration(minutes: 10));
        await mouse.moveTo(tester.getCenter(find.byType(TextButton)));
        await tester.pump(const Duration(milliseconds: 150));
        expect(calls, [route, route]);
        await mouse.removePointer();
      },
    );
  }

  testWidgets(
    'coalesces only in-flight prepare and releases on failure',
    variant: windows,
    (tester) async {
      final preparation = AuxiliaryWindowPreparation();
      final pending = Completer<bool>();
      var calls = 0;
      Future<void> prepare() => preparation.prepare(
        '/friends',
        friends: () {
          calls++;
          return pending.future;
        },
        notifications: () async => true,
        messages: () async => true,
      );
      final first = prepare();
      await prepare();
      expect(calls, 1);
      pending.completeError(StateError('fixture'));
      await expectLater(first, throwsStateError);
      await expectLater(prepare(), throwsStateError);
      expect(calls, 2);
    },
  );

  testWidgets('leaving at 100 ms cancels hover preparation', variant: windows, (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      _intent(AuxiliaryWindowPreparation(), calls, '/friends'),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1, 1));
    await mouse.moveTo(tester.getCenter(find.byType(TextButton)));
    await tester.pump(const Duration(milliseconds: 100));
    await mouse.moveTo(const Offset(1, 1));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
    await mouse.removePointer();
  });

  for (final leaveEarly in [false, true]) {
    testWidgets('focus dwell (leave early: $leaveEarly)', variant: windows, (
      tester,
    ) async {
      final calls = <String>[];
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _intent(AuxiliaryWindowPreparation(), calls, '/friends', focus: focus),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(calls, isEmpty);
      if (leaveEarly) {
        focus.unfocus();
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(calls, leaveEarly ? isEmpty : ['/friends']);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'direct button focus prepares its independent window',
    variant: windows,
    (tester) async {
      final calls = <String>[];
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _intent(AuxiliaryWindowPreparation(), calls, '/messages', focus: focus),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(calls, ['/messages']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dispose cancels dwell and early click still activates',
    variant: windows,
    (tester) async {
      final calls = <String>[];
      var opened = 0;
      await tester.pumpWidget(
        _intent(
          AuxiliaryWindowPreparation(),
          calls,
          '/friends',
          open: () => opened++,
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      await mouse.moveTo(tester.getCenter(find.byType(TextButton)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byType(TextButton));
      expect(opened, 1);
      expect(calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(calls, isEmpty);
      await mouse.removePointer();
    },
  );

  testWidgets('does not prepare outside Windows desktop', (tester) async {
    final calls = <String>[];
    await _prepare(AuxiliaryWindowPreparation(), calls, '/friends');
    expect(calls, isEmpty);
  });

  testWidgets(
    'shell has no startup window preparation after 10 seconds',
    variant: windows,
    (tester) async {
      size(tester, const Size(1600, 1000));
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        ),
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection.copyWith(
            accountSignedIn: true,
          ),
        ),
      );
      final preparation = _CountingPreparation();
      addTearDown(composition.dispose);
      await tester.pumpWidget(
        scopedApp(
          StarBridgeShell(
            composition: composition,
            exampleSceneControl: const ExampleSceneControl.hidden(),
            windowPreparation: preparation,
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pump(const Duration(seconds: 10));
      expect(preparation.requests, isEmpty);
      // Production top-bar intent wrappers must remain idle without interaction.
      final intents = tester.widgetList<WindowPrepareIntent>(
        find.byType(WindowPrepareIntent),
      );
      expect(intents, isNotEmpty);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('top-action-friends'))),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(preparation.requests, ['/friends']);
      for (final id in ['notifications', 'messages']) {
        await mouse.moveTo(
          tester.getCenter(find.byKey(ValueKey('top-action-$id'))),
        );
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(preparation.requests, ['/friends', '/notifications', '/messages']);
      await mouse.removePointer();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('dwell schedules no frames or rebuilds', variant: windows, (
    tester,
  ) async {
    var builds = 0, calls = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: WindowPrepareIntent(
            prepare: () async {
              calls++;
            },
            child: Builder(
              builder: (_) {
                builds++;
                return const SizedBox(width: 40, height: 40);
              },
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1, 1));
    await mouse.moveTo(tester.getCenter(find.byType(WindowPrepareIntent)));
    await tester.pump(const Duration(milliseconds: 150));
    expect(calls, 1);
    expect(builds, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, 1);
    expect(builds, 1);
    await mouse.removePointer();
  });
}

class _CountingPreparation extends AuxiliaryWindowPreparation {
  final requests = <String>[];

  @override
  Future<void> prepare(
    String route, {
    required Future<bool> Function() friends,
    required Future<bool> Function() notifications,
    required Future<bool> Function() messages,
  }) async {
    requests.add(route);
  }
}

Future<void> _prepare(
  AuxiliaryWindowPreparation preparation,
  List<String> calls,
  String route,
) => preparation.prepare(
  route,
  friends: () async {
    calls.add('/friends');
    return true;
  },
  notifications: () async {
    calls.add('/notifications');
    return true;
  },
  messages: () async {
    calls.add('/messages');
    return true;
  },
);

Widget _intent(
  AuxiliaryWindowPreparation preparation,
  List<String> calls,
  String route, {
  FocusNode? focus,
  VoidCallback? open,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: WindowPrepareIntent(
        prepare: () => _prepare(preparation, calls, route),
        child: TextButton(
          focusNode: focus,
          onPressed: open ?? () {},
          child: const Text('Open'),
        ),
      ),
    ),
  ),
);

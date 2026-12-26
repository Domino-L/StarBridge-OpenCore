import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/application_update_dialog.dart';
import 'package:starbridge_flutter/features/settings/application_update_install_guard.dart';
import 'package:starbridge_flutter/features/settings/application_update_status.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3bt_test.dart'
    show hit;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

const _cancel = Key('update-cancel');
const _install = Key('update-install');

/// Opens the dialog, starts preparing and hands the reply to the test. The
/// dialog result is the install ticket, or null when nothing was installed.
class _Fixture {
  final reply = Completer<Map<String, dynamic>>();
  final results = <String?>[];
  int cancellations = 0;

  Future<void> open(
    WidgetTester tester, {
    bool recovery = false,
    InteractionSuite suite = InteractionSuite.standard,
  }) async {
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await showDialog<String>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => ApplicationUpdateDialog(
                    initialStatus: ApplicationUpdateStatus.parse({
                      'schemaVersion': 1,
                      'state': recovery ? 'recovery-required' : 'available',
                      'currentVersion': '0.7.4',
                      'availableVersion': recovery ? '0.7.4' : '0.7.5',
                      'notes': recovery ? null : 'fixture',
                    }),
                    prepare: (_) => reply.future,
                    cancelPreparation: () => cancellations++,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        suite,
      ),
    );
    // Localizations load asynchronously, so the first frame is still empty.
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    if (!recovery) {
      await tester.tap(find.byKey(const Key('update-download')));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(_cancel), findsOneWidget);
  }

  Future<void> ready(WidgetTester tester, {bool recovery = false}) async {
    reply.complete({
      'schemaVersion': 1,
      'version': recovery ? '0.7.4' : '0.7.5',
      'ticket': 'a' * 32,
    });
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_install), findsOneWidget);
  }

  void stillOpen() {
    expect(results, isEmpty);
    expect(find.byKey(_install), findsOneWidget);
  }
}

void main() {
  for (final recovery in [false, true]) {
    final name = recovery ? 'recovery' : 'update';
    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets('$name $source installs only after the first second', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final f = _Fixture();
        await f.open(tester, recovery: recovery);
        await f.ready(tester, recovery: recovery);
        await hit(tester, source, 'update-install');
        f.stillOpen();
        await tester.pump(UpdateInstallGuard.window);
        f.stillOpen(); // The blocked press is dropped, not delayed.
        await hit(tester, source, 'update-install');
        await tester.pumpAndSettle();
        expect(f.results, ['a' * 32]);
        semantics.dispose();
      });
    }
  }

  testWidgets('pressing where cancel was does not install', (tester) async {
    final f = _Fixture();
    await f.open(tester);
    final cancel = tester.getCenter(find.byKey(_cancel));
    await f.ready(tester);
    // The same place, so the press really lands on the install button.
    expect(tester.getRect(find.byKey(_install)).contains(cancel), isTrue);
    await tester.tapAt(cancel);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(cancel);
    await tester.pumpAndSettle();
    f.stillOpen();
    expect(f.cancellations, 0);
  });

  for (final suite in InteractionSuite.values) {
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets(
        '$suite ${kind.name} press begun too early does not install when '
        'released late',
        (tester) async {
          final f = _Fixture();
          await f.open(tester, suite: suite);
          await f.ready(tester);
          await tester.pump(const Duration(milliseconds: 900));
          // Read once the status text has settled and the button stopped moving.
          final center = tester.getCenter(find.byKey(_install));
          final press = await tester.startGesture(center, kind: kind);
          await tester.pump(const Duration(milliseconds: 200));
          await press.up();
          await tester.pumpAndSettle();
          f.stillOpen();
          await tester.tapAt(center, kind: kind);
          await tester.pumpAndSettle();
          expect(f.results, ['a' * 32]);
        },
      );
    }

    testWidgets('$suite second finger does not clear an early press', (
      tester,
    ) async {
      final f = _Fixture();
      await f.open(tester, suite: suite);
      await f.ready(tester);
      await tester.pump(const Duration(milliseconds: 900));
      // Read once the status text has settled and the button stopped moving.
      final center = tester.getCenter(find.byKey(_install));
      final first = await tester.startGesture(center, pointer: 101);
      await tester.pump(const Duration(milliseconds: 150));
      final second = await tester.startGesture(center, pointer: 102);
      await tester.pump(const Duration(milliseconds: 50));
      await first.up();
      await tester.pump();
      f.stillOpen();
      await second.up();
      await tester.pumpAndSettle();
      f.stillOpen();
      await tester.tapAt(center, pointer: 103);
      await tester.pumpAndSettle();
      expect(f.results, ['a' * 32]);
    });
  }

  testWidgets('another held key does not block a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final f = _Fixture();
    await f.open(tester);
    await f.ready(tester);
    await tester.pump(UpdateInstallGuard.window);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyA);
    await hit(tester, 'reader', 'update-install');
    await tester.pumpAndSettle();
    expect(f.results, ['a' * 32]);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    semantics.dispose();
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    // The first repeat may come later than the whole window.
    for (final delay in const [
      Duration(milliseconds: 100),
      Duration(milliseconds: 1500),
    ]) {
      testWidgets(
        'holding ${key.keyLabel} with ${delay.inMilliseconds} ms repeats '
        'never installs, a new press does',
        (tester) async {
          final f = _Fixture();
          await f.open(tester);
          await f.ready(tester);
          Focus.of(
            tester.element(
              find.descendant(
                of: find.byKey(_install),
                matching: find.byType(Text),
              ),
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyDownEvent(key);
          for (var i = 0; i < 20; i++) {
            await tester.pump(delay);
            await tester.sendKeyRepeatEvent(key);
          }
          await tester.pump();
          f.stillOpen();
          await tester.sendKeyUpEvent(key);
          await tester.pump();
          f.stillOpen();
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(f.results, ['a' * 32]);
        },
      );
    }
  }

  testWidgets('impatient clicks do not extend the wait', (tester) async {
    final f = _Fixture();
    await f.open(tester);
    await f.ready(tester);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(_install));
    }
    f.stillOpen();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(_install));
    await tester.pumpAndSettle();
    expect(f.results, ['a' * 32]);
  });

  testWidgets('closing within the first second leaves no timer behind', (
    tester,
  ) async {
    final f = _Fixture();
    await f.open(tester);
    await f.ready(tester);
    await tester.tap(find.byKey(const Key('update-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(_install), findsNothing);
    expect(f.results, [null]);
    // A pending timer would fail the test when the tree is torn down.
  });
}

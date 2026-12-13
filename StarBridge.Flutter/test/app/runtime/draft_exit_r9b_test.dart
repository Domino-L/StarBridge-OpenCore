import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/application_draft_exit.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_draft.dart';
import 'package:starbridge_flutter/platform/lifecycle/in_memory_application_lifecycle.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(DraftFlushRegistry.stores.clear);
  test('a failed exit never authorizes a later exit to skip saving', () async {
    final gate = DraftExitConfirmation();
    var flushes = 0;
    Future<void> flush() async {
      flushes++;
      if (flushes == 1) throw StateError('disk full');
    }

    expect(await gate.confirm(flush: flush, onFailure: () async {}), false);
    // Represents another exit request after further editing.
    expect(await gate.confirm(flush: flush, onFailure: () async {}), true);
    expect(flushes, 2);
  });
  test('every participant is asked even when another engine never replies', () {
    fakeAsync((time) {
      final primary = Completer<void>();
      final messages = Completer<void>();
      var asked = false, done = false;
      flushDraftStores([
        () => primary.future,
        () {
          asked = true;
          return messages.future;
        },
      ]).then((_) => done = true);
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 4));
      expect(asked, true);
      expect(done, false);
      primary.complete();
      time.flushMicrotasks();
      expect(done, false);
      messages.complete();
      time.flushMicrotasks();
      expect(done, true);
    });
  });
  for (final edit in [false, true]) {
    testWidgets(
      'failed choice is revoked by ${edit ? 'editing' : 'a new exit attempt'}',
      (t) async {
        final lifecycle = InMemoryApplicationLifecycle();
        final gate = ApplicationDraftExit();
        BuildContext? context;
        await t.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [AppStringsDelegate()],
            supportedLocales: AppStrings.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  context = c;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        var flushes = 0;
        var fail = true;
        DraftFlushRegistry.stores.add(() {
          flushes++;
          if (fail) throw StateError('disk full');
        });
        expect(await gate.confirm(lifecycle, context), false);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        final oldAction = find.text(
          AppStrings.of(context!).text('draft.exit.quitAnyway'),
        );
        expect(oldAction, findsOneWidget);
        if (edit) {
          final draft = DirectMessageDraft(() {});
          draft.edit('edited after failed save');
          draft.dispose();
        } else {
          expect(await gate.confirm(lifecycle, context), false);
          expect(flushes, 2);
        }
        await t.tap(oldAction.first);
        expect(lifecycle.exitCount, 0);
        fail = false;
        expect(await gate.confirm(lifecycle, context), true);
        expect(flushes, edit ? 2 : 3);
        await t.pumpWidget(const SizedBox());
        lifecycle.dispose();
      },
    );
  }
}

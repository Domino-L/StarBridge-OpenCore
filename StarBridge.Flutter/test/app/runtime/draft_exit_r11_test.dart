import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/application_close_behavior.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_window_lifetime.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

import '../social_windows/social_window_test.dart' show native;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final lateFailure in [false, true]) {
    testWidgets(
      'native cancel releases close wait; late failure=$lateFailure',
      (t) async {
        const channel = MethodChannel('starbridge/application-lifecycle');
        final calls = <MethodCall>[];
        var epoch = 1;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'beginDraftExit') return epoch;
              if (call.method == 'completeDraftExit') return true;
              return null;
            });
        final lifecycle = MethodChannelApplicationLifecycle();
        final preferences = InMemoryAppPreferences(
          initial: AppPreferences.defaults.copyWith(
            applicationBehavior: AppPreferences.defaults.applicationBehavior
                .copyWith(
                  keepRunningInBackground: false,
                  closeBehaviorChoiceMade: true,
                ),
          ),
        );
        addTearDown(() {
          lifecycle.dispose();
          preferences.dispose();
          DraftFlushRegistry.stores.clear();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });
        final old = Completer<void>(), next = Completer<void>();
        var flushes = 0, handling = false, finished = 0;
        DraftFlushRegistry.stores.add(
          () => ++flushes == 1 ? old.future : next.future,
        );
        Future<void> close() async {
          if (handling) return;
          handling = true;
          try {
            await applyApplicationCloseBehavior(
              preferences: preferences,
              lifecycle: lifecycle,
              menuLifetime: MenuWindowLifetime(),
              navigatorContext: null,
              mounted: () => true,
            );
          } finally {
            handling = false;
            finished++;
          }
        }

        unawaited(close());
        await t.pump();
        await t.pump(const Duration(seconds: 3));
        expect(handling, true);
        await native(channel.name, 'draftExitVoided', {'epoch': 1});
        await t.pump();
        expect(
          handling,
          false,
          reason: 'native cancel must release runtime close latch',
        );
        expect(finished, 1);
        epoch = 3;
        unawaited(close());
        await t.pump();
        expect(flushes, 2);
        await t.pump(const Duration(seconds: 3));
        await native(channel.name, 'draftExitVoided', {'epoch': 1});
        await t.pump();
        expect(handling, true, reason: 'old void cannot end the new wait');
        if (lateFailure) {
          old.completeError(StateError('late save failure'));
        } else {
          old.complete();
        }
        await t.pump();
        expect(
          calls.where(
            (c) =>
                c.method == 'completeDraftExit' ||
                c.method == 'showAfterDraftFailure' ||
                c.method == 'cancelCloseRequest',
          ),
          isEmpty,
        );
        next.completeError(StateError('new save failure'));
        await t.pump();
        expect(
          calls
              .where((c) => c.method == 'showAfterDraftFailure')
              .single
              .arguments,
          {'epoch': 3},
          reason: 'new round can show its own failure notice',
        );
        expect(handling, false);
      },
    );
  }
}

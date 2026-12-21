import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/app/runtime/application_close_behavior.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/platform/lifecycle/in_memory_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_window_lifetime.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

import '../social_windows/social_window_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(DraftFlushRegistry.stores.clear);
  test('native full-exit request waits for flush confirmation', () async {
    final lifecycle = MethodChannelApplicationLifecycle();
    addTearDown(lifecycle.dispose);
    var flushed = false;
    DraftFlushRegistry.stores.add(() async {
      flushed = true;
    });
    expect(
      await fixture.native(
        'starbridge/application-lifecycle',
        'fullExitRequested',
        null,
      ),
      true,
    );
    expect(flushed, true);
  });
  test('native tray and quick-card share timeout-bounded draft request', () {
    final source = File('windows/runner/application_lifecycle_bridge.cpp')
        .readAsStringSync();
    final exit = source.substring(
      source.indexOf('  void ExitApplication() {'),
      source.indexOf('  void ShowSystemTrayMenu() {'),
    );
    expect(exit, contains('"fullExitRequested"'));
    expect(exit, contains('kDraftExitTimer, 3000'));
    expect(source, contains('draft_exit_.Timeout()'));
    // A saved draft moves on to the silent update stage, which has its own
    // time limit and still ends in ConfirmExit.
    expect(exit, contains('if (saved) {'));
    expect(exit, contains('"silentUpdateRequested"'));
    expect(exit, contains('SetTimer(window_, kSilentUpdateTimer, 18000'));
    expect(source, contains('silent_update_exit::Revoke(); ConfirmExit();'));
    expect(source, contains('ShowDraftExitNotice(true)'));
    expect(
      source,
      isNot(contains('if (draft_exit_.Timeout()) ConfirmExit();')),
    );
  });
  test('flush all attempts every store before reporting failure', () async {
    var second = false;
    await expectLater(
      flushDraftStores([
        () => throw StateError('disk full'),
        () {
          second = true;
        },
      ]),
      throwsStateError,
    );
    expect(second, true);
  });
  for (final fail in [false, true]) {
    testWidgets(
      'close=quit flush fail=$fail confirms and retries the full save step',
      (t) async {
        final preferences = InMemoryAppPreferences(
          initial: AppPreferences.defaults.copyWith(
            applicationBehavior: AppPreferences.defaults.applicationBehavior
                .copyWith(
                  keepRunningInBackground: false,
                  closeBehaviorChoiceMade: true,
                ),
          ),
        );
        final lifecycle = InMemoryApplicationLifecycle();
        addTearDown(lifecycle.dispose);
        addTearDown(preferences.dispose);
        BuildContext? context;
        await t.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            localizationsDelegates: const [
              AppStringsDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: AppStrings.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (value) {
                  context = value;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        var flushes = 0;
        await t.pumpAndSettle();
        DraftFlushRegistry.stores.add(() {
          flushes++;
          if (fail) throw StateError('disk full');
        });
        Future<void> close() => applyApplicationCloseBehavior(
          preferences: preferences,
          lifecycle: lifecycle,
          menuLifetime: MenuWindowLifetime(),
          navigatorContext: context,
          mounted: () => true,
        );
        await close();
        await t.pump();
        expect(flushes, 1);
        expect(lifecycle.exitCount, fail ? 0 : 1);
        expect(lifecycle.cancelledCloseCount, fail ? 1 : 0);
        if (fail) {
          expect(find.text('草稿未能保存。请重试，或选择仍然退出。'), findsOneWidget);
          await t.tap(find.text('仍然退出').first);
          await t.pump();
          expect(lifecycle.exitCount, 1);
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  test('exit failure copy exists in all product languages', () {
    for (final locale in AppStrings.supportedLocales) {
      expect(
        AppStrings.resolve(locale).text('draft.exit.saveFailed'),
        isNot('draft.exit.saveFailed'),
      );
    }
  });
}

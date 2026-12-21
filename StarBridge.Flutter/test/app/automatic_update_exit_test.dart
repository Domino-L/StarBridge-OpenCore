import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/application_close_behavior.dart';
import 'package:starbridge_flutter/app/runtime/automatic_update_guard.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_window_lifetime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // Default Android platform.

  for (final mode in ['guarded', 'allowed', 'tray', 'failed', 'cancelled']) {
    test('automatic update exit: $mode', () async {
      final preferences = InMemoryAppPreferences(
        initial: AppPreferences.defaults.copyWith(
          applicationBehavior: ApplicationBehaviorPreferences(
            launchAtStartup: false,
            startupChoiceMade: true,
            keepRunningInBackground: mode == 'tray',
            startMinimized: false,
            closeBehaviorChoiceMade: true,
            backgroundHintShown: true,
          ),
        ),
      );
      const channel = MethodChannel('starbridge/application-lifecycle');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'beginDraftExit') return 1;
        if (call.method == 'completeDraftExit') return true;
        return null;
      });
      final lifecycle = MethodChannelApplicationLifecycle();
      final guard = AutomaticUpdateGuard();
      final release = guard.register(() => mode == 'guarded');
      var handoffs = 0;
      try {
        await applyApplicationCloseBehavior(
          preferences: preferences,
          lifecycle: lifecycle,
          menuLifetime: MenuWindowLifetime(),
          navigatorContext: null,
          mounted: () => true,
          confirmExit: () async => mode != 'cancelled',
          silentUpdate: () => guard.onExit(() async {
            handoffs++;
            if (mode == 'failed') throw StateError('fixture failure');
          }),
        );
        expect(handoffs, ['allowed', 'failed'].contains(mode) ? 1 : 0);
        expect(
          calls.contains('exitApplication'),
          !['tray', 'cancelled'].contains(mode),
        );
        expect(calls.contains('hideToTray'), mode == 'tray');
        // No BuildContext or Navigator exists: any automatic prompt would fail.
        expect(calls.contains('showAfterDraftFailure'), isFalse);
      } finally {
        release();
        lifecycle.dispose();
        preferences.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  }

  test('guard registration is live and releases on disposal', () async {
    final guard = AutomaticUpdateGuard();
    var dirty = true;
    final release = guard.register(() => dirty);
    expect(guard.blocked, isTrue);
    dirty = false;
    expect(guard.blocked, isFalse);
    dirty = true;
    release();
    expect(guard.blocked, isFalse);
  });
}

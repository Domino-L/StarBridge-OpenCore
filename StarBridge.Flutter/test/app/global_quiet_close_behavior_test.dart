import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/application_close_behavior.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_window_lifetime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('closing to tray sends quiet and retains the one-time hint for a later close', () async {
    final preferences = InMemoryAppPreferences(
      initial: AppPreferences.defaults.copyWith(
        applicationBehavior: const ApplicationBehaviorPreferences(
          launchAtStartup: false,
          startupChoiceMade: true,
          keepRunningInBackground: true,
          startMinimized: false,
          closeBehaviorChoiceMade: true,
          backgroundHintShown: false,
        ),
      ),
    );
    const channel = MethodChannel('starbridge/application-lifecycle');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final lifecycle = MethodChannelApplicationLifecycle();
    final menu = MenuWindowLifetime();
    addTearDown(() {
      lifecycle.dispose();
      preferences.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    Future<void> close(bool quiet) => applyApplicationCloseBehavior(
      preferences: preferences,
      lifecycle: lifecycle,
      menuLifetime: menu,
      navigatorContext: null,
      mounted: () => true,
      isQuiet: () => quiet,
    );

    await close(true);
    expect(calls.single.method, 'hideToTray');
    expect(calls.single.arguments, {'showHint': false, 'quiet': true});
    expect(
      preferences
          .projection
          .value
          .confirmed!
          .applicationBehavior
          .backgroundHintShown,
      isFalse,
    );

    await close(false);
    expect(calls.last.method, 'hideToTray');
    expect(calls.last.arguments, {'showHint': true, 'quiet': false});
    expect(
      preferences
          .projection
          .value
          .confirmed!
          .applicationBehavior
          .backgroundHintShown,
      isTrue,
    );

    await close(false);
    expect(calls.last.arguments, {'showHint': false, 'quiet': false});
  });
}

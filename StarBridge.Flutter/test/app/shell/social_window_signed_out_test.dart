import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/platform/host/desktop_notification_port.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

class _Desktop
    implements
        DesktopNotificationPort,
        DesktopNotificationActivationPort,
        DesktopNotificationDestinationPort {
  _Desktop(this.destination);
  final String destination;
  final clicks = StreamController<DesktopReminderActivation>.broadcast();
  @override
  Stream<DesktopReminderActivation> get activations => clicks.stream;
  @override
  bool isCurrent(DesktopReminderActivation activation) => true;
  @override
  Future<bool> consume(DesktopReminderActivation activation) async => true;
  @override
  Future<String?> consumeDestination(
    DesktopReminderActivation activation,
  ) async => destination;
  @override
  Future<bool> show(
    String title,
    String message, {
    bool test = false,
    String? ticket,
  }) async => false;
  @override
  Future<void> clear() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  const destinations = {
    'friends': 'friendRequests',
    'notifications': 'notificationInbox',
    'messages': 'directMessages',
  };
  for (final entry in destinations.entries) {
    for (final source in ['route', 'reminder']) {
      for (final previouslySignedIn in [false, true]) {
        testWidgets(
          '${entry.key} $source denied signed out (previously signed in: $previouslySignedIn)',
          variant: TargetPlatformVariant.only(TargetPlatform.windows),
          (tester) async {
            size(tester, const Size(1600, 1000));
            final messenger = tester.binding.defaultBinaryMessenger;
            final windowCalls = <MethodCall>[];
            for (final kind in destinations.keys) {
              final channel = MethodChannel('starbridge/$kind-primary');
              messenger.setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'show' || call.method == 'prepare') {
                  windowCalls.add(call);
                }
                return true;
              });
              addTearDown(
                () => messenger.setMockMethodCallHandler(channel, null),
              );
            }
            final desktop = _Desktop(entry.value);
            final chrome = InMemoryShellChrome(
              initial: InMemoryShellChrome.connectedProjection.copyWith(
                accountSignedIn: previouslySignedIn,
              ),
            );
            final composition = AppComposition.forTest(
              shellChrome: chrome,
              windowChrome: InMemoryWindowChrome(),
              desktopNotifications: desktop,
            );
            final requests = ValueNotifier<OpenDestinationIntent?>(null);
            addTearDown(() async {
              await tester.pumpWidget(const SizedBox());
              composition.dispose();
              requests.dispose();
              await desktop.clicks.close();
            });
            await tester.pumpWidget(
              scopedApp(
                StarBridgeShell(
                  composition: composition,
                  navigationRequests: requests,
                  exampleSceneControl: const ExampleSceneControl.hidden(),
                ),
                InteractionSuite.standard,
              ),
            );
            await tester.pumpAndSettle();
            requests.value = const OpenDestinationIntent('/settings/privacy');
            await tester.pumpAndSettle();
            final navigation = tester
                .widget<ShellWorkspaceNavigator>(
                  find.byType(ShellWorkspaceNavigator),
                )
                .navigation;
            final previous = navigation.selected;
            var selections = 0;
            navigation.addListener(() => selections++);
            // No intervening frame: the gate must read the current projection.
            chrome.replace(
              chrome.projection.value.copyWith(accountSignedIn: false),
            );
            if (source == 'route') {
              requests.value = OpenDestinationIntent('/${entry.key}');
            } else {
              desktop.clicks.add(const DesktopReminderActivation('fixture', 1));
            }
            await tester.pumpAndSettle();
            expect(windowCalls, isEmpty);
            expect(navigation.selected, same(previous));
            expect(selections, 0);
            final strings = AppStrings.of(
              tester.element(find.byType(StarBridgeShell)),
            );
            expect(
              find.text(strings.text(entry.key == 'messages' ? 'socialWindow.chatSignInRequired' : 'socialWindow.signInRequired')),
              findsOneWidget,
            );
            expect(
              find.text(strings.text('socialWindow.unavailable')),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}

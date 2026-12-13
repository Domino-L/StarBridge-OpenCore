import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_binding.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/shared/diagnostics/loading_metrics.dart';

import '../friends_window/friends_window_binding_test.dart' as friends;
import 'social_window_test.dart' as social;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final kind in ['messages', 'notifications']) {
    testWidgets(
      '$kind hidden identical-view reopening schedules a frame and paints once',
      (tester) async {
        final channel = MethodChannel('starbridge/$kind-surface');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final painted = <int>[];
        Map<String, Object?> snapshot(int opening) => {
          'opening': opening,
          'revision': 1,
          'view': jsonEncode({'scope': 'fixture', 'targetVersion': 0}),
        };
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'ready') return snapshot(1);
          if (call.method == 'painted') {
            painted.add((call.arguments as Map)['opening'] as int);
          }
          if (call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'directory') {
            return <Object?>[];
          }
          return null;
        });
        addTearDown(() {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          messenger.setMockMethodCallHandler(channel, null);
        });
        await tester.pumpWidget(SocialWindowApp(kind: kind));
        await tester.pumpAndSettle();
        expect(painted, [1]);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(tester.binding.framesEnabled, isFalse);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await social.native(channel.name, 'snapshot', {
          ...snapshot(1),
          'revision': 2,
        });
        expect(tester.binding.hasScheduledFrame, isFalse);
        await social.native(channel.name, 'snapshot', snapshot(2));
        expect(tester.binding.hasScheduledFrame, isTrue);
        expect(painted, [1]);
        await tester.pump();
        expect(painted, [1, 2]);
        await tester.pump();
        expect(painted, [1, 2]);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'primary frame snapshot follows theme and locale for all windows',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final kind in ['friends', 'messages', 'notifications']) {
        final preferences = InMemoryAppPreferences();
        final channel = MethodChannel('starbridge/$kind-primary');
        final calls = <MethodCall>[];
        final failures = <String>[];
        final navigations = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'show' ? true : null;
        });
        final inbox = NotificationInboxController(null);
        final friendBinding = kind == 'friends'
            ? FriendsWindowBinding(
                preferences: preferences,
                create: (publish) =>
                    MenuFriendsSession(friends.Port(), publish),
                onOpeningFailed: () => failures.add(kind),
                openChat: (_, _) async {},
                openMessages: (_) async {},
                openProfile: (_) async {},
              )
            : null;
        final socialBinding = kind == 'friends'
            ? null
            : SocialWindowBinding(
                kind: kind,
                preferences: preferences,
                messages: social.Port(),
                inbox: inbox,
                navigate: (route) async => navigations.add(route),
                onOpeningFailed: () => failures.add(kind),
              );
        Future<bool> open() => friendBinding?.open() ?? socialBinding!.open();
        Map snapshot() =>
            calls.lastWhere((call) => call.method == 'show').arguments as Map;
        for (final mode in AppearanceMode.values) {
          await preferences.setAppearanceMode(mode);
          for (final locale in [
            const Locale('zh', 'CN'),
            const Locale('en', 'US'),
            const Locale('zh', 'TW'),
          ]) {
            await preferences.setLocale(locale);
            expect(await open(), isTrue);
            await tester.pump();
            final tokens = StyleRegistry()
                .resolve(
                  preferences.projection.value.effective.designStyleId,
                  mode,
                )
                .tokens;
            final titles = switch (locale.countryCode) {
              'US' => ['Friends', 'Chat', 'Notifications'],
              'TW' => ['好友', '聊天', '通知'],
              _ => ['好友', '聊天', '通知'],
            };
            expect(snapshot()['frame'], {
              'background': tokens.surfaces.raised.fill.toARGB32(),
              'border': tokens.surfaces.windowFrame.toARGB32(),
              'caption': tokens.surfaces.chrome.fill.toARGB32(),
              'captionLine': tokens.surfaces.chrome.border.toARGB32(),
              'titleColor': tokens.colors.textSecondary.toARGB32(),
              'title':
                  titles[[
                    'friends',
                    'messages',
                    'notifications',
                  ].indexOf(kind)],
            });
          }
        }
        // A show already answered true cannot answer false on a later timeout.
        // A generation-scoped failure only reports once; it never navigates.
        final opening = snapshot()['opening'];
        final rows = <Map<String, Object>>[];
        final metrics = LoadingMetrics(nowUs: () => 1, write: rows.add);
        await runZoned(
          () =>
              social.native(channel.name, 'contentShown', {'opening': opening}),
          zoneValues: {loadingMetricsZoneKey: metrics},
        );
        expect(rows.single['phase'], 'contentPainted');
        await social.native(channel.name, 'openingFailed', {
          'opening': opening,
        });
        expect(failures, [kind]);
        expect(navigations, isEmpty);
        await social.native(channel.name, 'openingFailed', {
          'opening': opening,
        });
        expect(failures, [kind], reason: 'opening failure is consumed once');
        expect(navigations, isEmpty);
        friendBinding?.dispose();
        socialBinding?.dispose();
        await tester.pump();
        inbox.dispose();
        preferences.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );
}

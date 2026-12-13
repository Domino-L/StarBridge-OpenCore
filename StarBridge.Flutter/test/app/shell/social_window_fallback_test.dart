import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/routing/user_page_navigation.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_content.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show size;

void main() {
  for (final kind in ['friends', 'messages', 'notifications']) {
    testWidgets('$kind descriptor is a window-only placeholder', (
      tester,
    ) async {
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
      );
      addTearDown(composition.dispose);
      final descriptor = composition.features.byRoute('/$kind');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(builder: descriptor.buildDestination),
        ),
      );

      expect(find.byType(DirectMessagesPage), findsNothing);
      expect(find.byType(NotificationInboxPage), findsNothing);
      expect(find.byType(SizedBox), findsOneWidget);
      // Messages unread needs a host (null in this composition); friends and
      // notifications counts always exist.
      if (kind != 'messages') expect(descriptor.attentionCount, isNotNull);
      // Friends and messages warm their data on hover; notifications do not.
      if (kind != 'notifications') {
        expect(descriptor.prefetch, isNotNull);
      } else {
        expect(descriptor.prefetch, isNull);
      }
    });

    for (final result in ['shown', 'refused', 'missingPlugin']) {
      testWidgets(
        '$kind $result keeps the selected workspace',
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
        (tester) async {
          size(tester, const Size(1600, 1000));
          final messenger = tester.binding.defaultBinaryMessenger;
          final channel = MethodChannel('starbridge/$kind-primary');
          final shows = <MethodCall>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method != 'show') return null;
            shows.add(call);
            if (result == 'missingPlugin') throw MissingPluginException();
            return result == 'shown';
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
          addTearDown(composition.dispose);
          final requests = ValueNotifier<OpenDestinationIntent?>(null);
          addTearDown(requests.dispose);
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
          final target = Conversation(
            'conversation-fixture',
            'Fixture',
            '',
            DateTime.utc(2026),
            0,
            'friend',
          );
          if (kind == 'messages') {
            await composition.openMessagesWindow!(target);
          }
          var selections = 0;
          navigation.addListener(() => selections++);
          await tester.tap(find.byKey(ValueKey('top-action-$kind')));
          await tester.pumpAndSettle();
          expect(shows, hasLength(kind == 'messages' ? 2 : 1));
          if (kind == 'messages') {
            final view = jsonDecode(
              (shows.first.arguments as Map)['view'] as String,
            ) as Map;
            expect((view['target'] as Map)['ref'], target.ref);
          }
          expect(navigation.selected, same(previous));
          expect(selections, 0);

          expect(find.byType(DirectMessagesPage), findsNothing);
          expect(find.byType(NotificationInboxPage), findsNothing);
          final message = AppStrings.of(
            tester.element(find.byType(StarBridgeShell)),
          ).text('socialWindow.unavailable');
          if (result == 'shown') {
            expect(find.text(message), findsNothing);
            // Reopening focuses the same native opening instead of selecting a page.
            await tester.tap(find.byKey(ValueKey('top-action-$kind')));
            await tester.pumpAndSettle();
            expect(shows, hasLength(kind == 'messages' ? 3 : 2));
            expect(
              (shows.last.arguments as Map)['opening'],
              (shows.first.arguments as Map)['opening'],
            );
            final opening = (shows.first.arguments as Map)['opening'];
            Future<void> failOpening() => messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('openingFailed', {'opening': opening}),
              ),
              (_) {},
            );
            await failOpening();
            await tester.pumpAndSettle();
            expect(find.text(message), findsOneWidget);
            await failOpening();
            await tester.pumpAndSettle();
            expect(
              shows,
              hasLength(kind == 'messages' ? 3 : 2),
              reason: 'paint failure must not reopen itself',
            );
          } else {
            expect(find.text(message), findsOneWidget);
          }
          expect(navigation.selected, same(previous));
          expect(selections, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  for (final title in ['navigation.profile']) {
    testWidgets('$title user page keeps the prior navigation highlight', (
      tester,
    ) async {
      size(tester, const Size(1600, 1000));
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
      );
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final userNavigation = UserPageNavigation();
      addTearDown(composition.dispose);
      addTearDown(requests.dispose);
      await tester.pumpWidget(
        scopedApp(
          StarBridgeShell(
            composition: composition,
            navigationRequests: requests,
            userNavigation: userNavigation,
            exampleSceneControl: const ExampleSceneControl.hidden(),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/settings/privacy');
      await tester.pumpAndSettle();
      final previous = tester
          .widget<ShellWorkspaceContent>(find.byType(ShellWorkspaceContent))
          .selected;
      unawaited(
        userNavigation.open!(
          tester.element(find.byType(StarBridgeShell)),
          (_) => const Text('Conversation fixture'),
          title,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Conversation fixture'), findsOneWidget);
      expect(
        tester
            .widget<ShellWorkspaceContent>(find.byType(ShellWorkspaceContent))
            .selected,
        same(previous),
      );

      await tester.pumpWidget(const SizedBox());
    });
  }
}

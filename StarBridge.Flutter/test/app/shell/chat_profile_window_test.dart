import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_visitor_actions.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show size, loadFonts;
import '../../features/friends/user_interaction_test.dart' show MenuPort;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

void main() {
  setUpAll(loadFonts);
  for (final shown in [false, true]) {
    testWidgets(
      'visitor message preserves profile; window shown=$shown',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        size(tester, const Size(1600, 1000));
        const channel = MethodChannel('starbridge/messages-primary');
        final calls = <Map>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'show') {
            calls.add(call.arguments as Map);
            return shown;
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final users = MenuPort();
        addTearDown(users.changes.close);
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
        final navigation = UserPageNavigation();
        await tester.pumpWidget(
          scopedApp(
            StarBridgeShell(
              composition: composition,
              userNavigation: navigation,
              exampleSceneControl: const ExampleSceneControl.hidden(),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        unawaited(
          navigation.open!(
            tester.element(find.byType(StarBridgeShell)),
            (_) => UserInteractionScope(
              navigation: navigation,
              port: users,
              child: Column(
                children: [
                  const Text('Visitor profile'),
                  PersonalProfileVisitorActions(
                    port: users,
                    target: const UserTarget('friend', 'peer'),
                    callsign: 'Peer',
                    gameHandle: 'Peer_Handle',
                  ),
                ],
              ),
            ),
            'navigation.profile',
          ),
        );
        await tester.pumpAndSettle();
        final message = find.byKey(const ValueKey('profile-visitor-message'));
        await tester.tap(message);
        await tester.pumpAndSettle();
        expect(calls, hasLength(1));
        expect(
          (jsonDecode(calls.single['view'] as String)['target'] as Map)['ref'],
          users.row!.chatTargetRef,
        );
        expect(find.text('Visitor profile'), findsOneWidget);
        expect(find.byType(DirectMessagesPage), findsNothing);
        expect(
          find.text('窗口暂时打不开，请稍后再试'),
          shown ? findsNothing : findsOneWidget,
        );
        if (shown) {
          await tester.tap(message);
          await tester.pumpAndSettle();
          expect(calls, hasLength(2));
          expect(calls.last['opening'], calls.first['opening']);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
